# Задание 3.1. Трейсинг с OpenTelemetry и Jaeger в Minikube

Архитектурное решение по трейсингу (задание 3) — в файле [Архитектурное решение по трейсингу.md](Архитектурное%20решение%20по%20трейсингу.md). Здесь — MVP из задания 3.1: Jaeger в Minikube и два сервиса, вызов которых целиком попадает в один трейс.

## Что сделано

| Сервис | Роль в MVP | Метод | Что пишет в трейс |
| :-- | :-- | :-- | :-- |
| `service-a` | Сервис заказов | `GET /` — создаёт заказ и запрашивает стоимость у `service-b` | Входящий HTTP-запрос, спан `create_order` (`order.id`, `order.price`, события смены статуса), исходящий HTTP-запрос |
| `service-b` | Сервис расчёта стоимости | `GET /?order_id=...` — «считает» цену | Входящий HTTP-запрос, спан `calculate_price` (`order.id`, `model.polygons`, `order.price`) |

- Сервисы написаны на Python (Flask + waitress) с OpenTelemetry SDK. У каждого один REST-метод `GET /`. Кроме него есть служебный `GET /healthz` для проверки готовности в Kubernetes, в трейсы он не попадает.
- `FlaskInstrumentor` создаёт спаны входящих запросов, `RequestsInstrumentor` — исходящих. Он же добавляет в запрос к `service-b` заголовок W3C `traceparent`, поэтому `service-b` продолжает тот же трейс.
- Спаны отправляются по OTLP/HTTP в коллектор Jaeger `simplest-collector:4318`. Адрес и имя сервиса задаются переменными окружения в [k8s/services.yaml](k8s/services.yaml).
- Конфигурация Jaeger [k8s/jaeger-instance.yaml](k8s/jaeger-instance.yaml) — из репозитория DevOps без изменений. В [k8s/services.yaml](k8s/services.yaml) к шаблону добавлены переменные окружения, проверка готовности и лимиты ресурсов.
- Версии cert-manager (1.13.3) и Jaeger Operator (1.51.0) заданы README из репозитория DevOps, их не менял.
- Образы собраны на `python:3.12-alpine`: в нём есть `wget`, которым сервис вызывают по README.

## Структура

```
Task3/
├── k8s/
│   ├── jaeger-instance.yaml   # экземпляр Jaeger (allInOne, хранение в памяти)
│   └── services.yaml          # Deployment и Service для service-a и service-b
├── services/
│   ├── service-a/             # app.py, requirements.txt, Dockerfile
│   └── service-b/
├── run.sh                     # прогон всех шагов ниже одной командой
├── jaeger-trace.png           # скриншот трейса в Jaeger UI
├── jaeger-search.png          # скриншот поиска трейсов service-a
└── jaeger-trace.json          # тот же трейс, выгруженный из Jaeger API
```

## Требования

Minikube, kubectl, Docker.

## Запуск

Все шаги ниже выполняет скрипт `bash run.sh`: он поднимает отдельный профиль minikube `alexandrite`, проверяет трейс через Jaeger API и снимает скриншоты. Вручную — так, из папки `Task3`.

### 1. Запуск Minikube

```bash
minikube start --addons=ingress
```

### 2. Установка cert-manager

```bash
kubectl apply -f https://github.com/cert-manager/cert-manager/releases/download/v1.13.3/cert-manager.yaml
kubectl -n cert-manager wait --for=condition=Available deployment --all --timeout=300s
```

### 3. Развёртывание Jaeger

```bash
kubectl create namespace observability
kubectl create -f https://github.com/jaegertracing/jaeger-operator/releases/download/v1.51.0/jaeger-operator.yaml -n observability
# sidecar kube-rbac-proxy в манифесте v1.51.0 ссылается на закрытый реестр gcr.io/kubebuilder — берём образ из quay.io
kubectl -n observability set image deployment/jaeger-operator kube-rbac-proxy=quay.io/brancz/kube-rbac-proxy:v0.13.1
kubectl -n observability wait --for=condition=Available deployment/jaeger-operator --timeout=300s
kubectl apply -f k8s/jaeger-instance.yaml
```

**Почему нужна замена образа.** Манифест оператора v1.51.0 запускает рядом с оператором sidecar `kube-rbac-proxy` из `gcr.io/kubebuilder`. Этот реестр закрыт, образ не скачивается, под оператора остаётся неготовым, и экземпляр Jaeger не создаётся. Тот же образ публикует автор проекта в `quay.io/brancz/kube-rbac-proxy`. Если и он недоступен, sidecar можно убрать: он только защищает метрики оператора. Так делает `run.sh` как запасной вариант.

Если `kubectl apply` ответит ошибкой вебхука, подождите 10–20 секунд и повторите: вебхук оператора стартует чуть позже пода.

### 4. Сборка и деплой сервисов

```bash
minikube image build -t service-a:latest services/service-a/
minikube image build -t service-b:latest services/service-b/
kubectl apply -f k8s/services.yaml
```

## Проверка

### Вызов service-a, который вызывает service-b

```bash
kubectl exec -it $(kubectl get pods -l app=service-a -o jsonpath='{.items[0].metadata.name}') -- wget -qO- http://service-a:8080
```

Ответ содержит номер заказа, цену от `service-b` и идентификатор трейса:

```json
{"order_id":"ORD-...","price":...,"status":"PRICE_CALCULATED","trace_id":"..."}
```

### Jaeger UI

```bash
kubectl port-forward svc/simplest-query 16686:16686
```

Откройте http://localhost:16686, выберите сервис `service-a` и нажмите **Find Traces**.

## Результат

Прогон 04.12.2026 на minikube (профиль `alexandrite`, macOS arm64), скрипт `run.sh`. Три вызова `service-a`, каждый дал один трейс из пяти спанов двух сервисов.

Трейс `d899d242eb20bfcc434a4852c632656c` — вызов `service-a`, который вызывает `service-b`, целиком в одном трейсе:

![Трейс в Jaeger UI](jaeger-trace.png)

| Сервис | Спан | Длительность |
| :-- | :-- | --: |
| service-a | `GET /` — входящий запрос | 213,4 мс |
| service-a | `create_order` — бизнес-операция | 211,8 мс |
| service-a | `GET` — исходящий запрос к service-b | 210,2 мс |
| service-b | `GET /` — входящий запрос | 206,1 мс |
| service-b | `calculate_price` — расчёт стоимости | 203,5 мс |

Поиск по сервису `service-a` — три трейса, в каждом спаны обоих сервисов:

![Поиск трейсов в Jaeger UI](jaeger-search.png)

Тот же трейс, выгруженный из Jaeger API: [jaeger-trace.json](jaeger-trace.json).
