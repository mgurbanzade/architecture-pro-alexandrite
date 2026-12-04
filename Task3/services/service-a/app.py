"""service-a — сервис заказов (MVP).

GET / создаёт заказ и запрашивает его стоимость у service-b.
Вызов service-b идёт в том же трейсе: RequestsInstrumentor добавляет
в HTTP-запрос заголовок W3C traceparent, а service-b продолжает трейс.
"""
import os
import uuid

import requests
from flask import Flask, jsonify
from opentelemetry import trace
from opentelemetry.exporter.otlp.proto.http.trace_exporter import OTLPSpanExporter
from opentelemetry.instrumentation.flask import FlaskInstrumentor
from opentelemetry.instrumentation.requests import RequestsInstrumentor
from opentelemetry.sdk.resources import Resource
from opentelemetry.sdk.trace import TracerProvider
from opentelemetry.sdk.trace.export import BatchSpanProcessor
from waitress import serve

SERVICE_NAME = os.getenv("OTEL_SERVICE_NAME", "service-a")
SERVICE_B_URL = os.getenv("SERVICE_B_URL", "http://service-b:8080/")
PORT = int(os.getenv("PORT", "8080"))

# Провайдер трейсов: имя сервиса и окружение попадают в каждый спан.
# Адрес коллектора берётся из OTEL_EXPORTER_OTLP_ENDPOINT (+ /v1/traces).
provider = TracerProvider(resource=Resource.create({
    "service.name": SERVICE_NAME,
    "service.namespace": "alexandrite",
    "deployment.environment": os.getenv("DEPLOY_ENV", "mvp"),
}))
provider.add_span_processor(BatchSpanProcessor(OTLPSpanExporter()))
trace.set_tracer_provider(provider)
tracer = trace.get_tracer("alexandrite.orders")

app = Flask(__name__)
FlaskInstrumentor().instrument_app(app, excluded_urls="healthz")  # входящие HTTP-запросы
RequestsInstrumentor().instrument()                                # исходящие HTTP-запросы


@app.get("/")
def create_order():
    order_id = f"ORD-{uuid.uuid4().hex[:8].upper()}"
    with tracer.start_as_current_span("create_order") as span:
        span.set_attribute("order.id", order_id)
        span.set_attribute("order.source", "b2c")
        span.add_event("order.status_changed", {"order.status": "SUBMITTED"})

        resp = requests.get(SERVICE_B_URL, params={"order_id": order_id}, timeout=5)
        resp.raise_for_status()
        price = resp.json()["price"]

        span.set_attribute("order.price", price)
        span.add_event("order.status_changed", {"order.status": "PRICE_CALCULATED"})
        trace_id = format(span.get_span_context().trace_id, "032x")

    return jsonify(order_id=order_id, status="PRICE_CALCULATED", price=price, trace_id=trace_id)


@app.get("/healthz")
def healthz():
    return "ok"


if __name__ == "__main__":
    serve(app, host="0.0.0.0", port=PORT)
