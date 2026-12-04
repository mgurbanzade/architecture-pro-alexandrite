"""service-b — сервис расчёта стоимости (MVP).

GET /?order_id=... «считает» стоимость изделия. FlaskInstrumentor читает
заголовок traceparent из запроса service-a, поэтому спаны service-b
попадают в тот же трейс.
"""
import os
import random
import time

from flask import Flask, jsonify, request
from opentelemetry import trace
from opentelemetry.exporter.otlp.proto.http.trace_exporter import OTLPSpanExporter
from opentelemetry.instrumentation.flask import FlaskInstrumentor
from opentelemetry.sdk.resources import Resource
from opentelemetry.sdk.trace import TracerProvider
from opentelemetry.sdk.trace.export import BatchSpanProcessor
from waitress import serve

SERVICE_NAME = os.getenv("OTEL_SERVICE_NAME", "service-b")
PORT = int(os.getenv("PORT", "8080"))

provider = TracerProvider(resource=Resource.create({
    "service.name": SERVICE_NAME,
    "service.namespace": "alexandrite",
    "deployment.environment": os.getenv("DEPLOY_ENV", "mvp"),
}))
provider.add_span_processor(BatchSpanProcessor(OTLPSpanExporter()))
trace.set_tracer_provider(provider)
tracer = trace.get_tracer("alexandrite.pricing")

app = Flask(__name__)
FlaskInstrumentor().instrument_app(app, excluded_urls="healthz")


@app.get("/")
def calculate_price():
    order_id = request.args.get("order_id", "unknown")
    with tracer.start_as_current_span("calculate_price") as span:
        polygons = random.randint(20_000, 500_000)
        span.set_attribute("order.id", order_id)
        span.set_attribute("model.polygons", polygons)
        # Имитация расчёта: время растёт с числом полигонов (в реальном MES — минуты).
        time.sleep(0.05 + polygons / 2_000_000)
        price = round(1500 + polygons * 0.02, 2)
        span.set_attribute("order.price", price)
    return jsonify(order_id=order_id, price=price)


@app.get("/healthz")
def healthz():
    return "ok"


if __name__ == "__main__":
    serve(app, host="0.0.0.0", port=PORT)
