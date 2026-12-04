#!/usr/bin/env bash
# Прогон задания 3.1: Jaeger в Minikube + два сервиса с OpenTelemetry.
# Повторяет шаги README в отдельном профиле minikube (существующие кластеры не трогает),
# проверяет, что вызов service-a -> service-b попал в один трейс, и снимает скриншоты Jaeger UI.
#
#   bash Task3/run.sh             # полный прогон (кластер пересоздаётся)
#   REUSE=1 bash Task3/run.sh     # использовать уже запущенный профиль
#
# Журналы: Task3/.logs (в git не попадают). Итог: Task3/.logs/summary.txt
set -uo pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
LOG="${DIR}/.logs"
PROFILE="${PROFILE:-alexandrite}"
CERT_MANAGER_URL="https://github.com/cert-manager/cert-manager/releases/download/v1.13.3/cert-manager.yaml"
JAEGER_OPERATOR_URL="https://github.com/jaegertracing/jaeger-operator/releases/download/v1.51.0/jaeger-operator.yaml"
CHROME="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
mkdir -p "${LOG}"
SUMMARY="${LOG}/summary.txt"
: > "${SUMMARY}"

say()    { printf '\n=== %s\n' "$*" | tee -a "${SUMMARY}"; }
result() { printf '  %s\n' "$*" | tee -a "${SUMMARY}"; }
fail()   { result "[FAIL] $*"; echo; echo "Прогон остановлен. Журналы: ${LOG}"; exit 1; }
# step <журнал> <описание> <команда...>
step() {
  local name="$1" desc="$2"; shift 2
  { echo "+ $*"; echo; } > "${LOG}/${name}.log"
  "$@" >> "${LOG}/${name}.log" 2>&1
  local rc=$?
  echo "rc=${rc}" >> "${LOG}/${name}.log"
  if [ "${rc}" -eq 0 ]; then result "[OK]   ${desc}"; else result "[FAIL] ${desc} (rc=${rc}, см. .logs/${name}.log)"; fi
  return "${rc}"
}
# retry <попыток> <пауза> <команда...>
retry() {
  local n="$1" pause="$2" i; shift 2
  for i in $(seq 1 "${n}"); do
    "$@" && return 0
    echo "попытка ${i}/${n} не удалась, жду ${pause} с"; sleep "${pause}"
  done
  return 1
}

# diag <журнал>: состояние кластера для разбора сбоя
diag() {
  {
    echo "### pods"; kubectl get pods -A -o wide
    echo; echo "### deployment jaeger-operator"; kubectl -n observability describe deployment jaeger-operator
    echo; echo "### pods jaeger-operator"; kubectl -n observability describe pods
    echo; echo "### events observability"; kubectl -n observability get events --sort-by=.lastTimestamp | tail -40
    echo; echo "### events default"; kubectl get events --sort-by=.lastTimestamp | tail -40
    for app in service-a service-b; do
      echo; echo "### logs ${app}"; kubectl logs -l app="${app}" --tail=40 --all-containers --prefix 2>&1
      echo "### previous logs ${app}"; kubectl logs -l app="${app}" --tail=40 --previous --prefix 2>&1
    done
  } > "${LOG}/$1.log" 2>&1
  result "        диагностика: .logs/$1.log"
}

# ---------------------------------------------------------------------------------------
say "0. Окружение"
{
  date; uname -a; sw_vers 2>/dev/null
  echo; minikube version; echo; kubectl version --client
  echo; docker version --format 'docker server {{.Server.Version}}' 2>&1
  echo; minikube profile list 2>&1
} > "${LOG}/00-env.log" 2>&1
for c in minikube kubectl docker curl python3; do
  command -v "${c}" >/dev/null 2>&1 || fail "не найдена команда ${c}"
done
docker info >/dev/null 2>&1 || fail "Docker не запущен: откройте Docker Desktop и повторите"
result "[OK]   minikube, kubectl, docker, curl, python3 найдены"

# ---------------------------------------------------------------------------------------
say "1. Minikube (профиль ${PROFILE}, аддон ingress)"
if [ "${REUSE:-0}" != "1" ]; then
  if minikube profile list 2>/dev/null | grep -qw "${PROFILE}"; then
    echo "  удаляю старый профиль ${PROFILE}..."
    minikube delete -p "${PROFILE}" > "${LOG}/01-minikube-delete.log" 2>&1
  fi
  echo "  minikube start: 2-5 минут..."
  step 01-minikube-start "minikube start --addons=ingress" \
    minikube start -p "${PROFILE}" --addons=ingress || fail "minikube не запустился"
fi
kubectl config use-context "${PROFILE}" >/dev/null || fail "нет контекста ${PROFILE}"
step 01-node-ready "узел готов" kubectl wait --for=condition=Ready node --all --timeout=300s || fail "узел не готов"

# ---------------------------------------------------------------------------------------
say "2. cert-manager v1.13.3"
step 02-cert-manager-apply "cert-manager установлен" kubectl apply -f "${CERT_MANAGER_URL}" || fail "cert-manager"
step 02-cert-manager-ready "cert-manager готов" kubectl -n cert-manager wait --for=condition=Available \
  deployment/cert-manager deployment/cert-manager-webhook deployment/cert-manager-cainjector --timeout=300s \
  || fail "cert-manager не готов"

# ---------------------------------------------------------------------------------------
say "3. Jaeger Operator v1.51.0 и экземпляр Jaeger simplest"
kubectl create namespace observability > "${LOG}/03-namespace.log" 2>&1 || true
# create, как в README: CRD Jaeger слишком велик для kubectl apply (лимит аннотации).
kubectl create -f "${JAEGER_OPERATOR_URL}" -n observability > "${LOG}/03-operator-create.log" 2>&1 || \
  grep -q "AlreadyExists" "${LOG}/03-operator-create.log" || fail "Jaeger Operator не установлен (.logs/03-operator-create.log)"
result "[OK]   Jaeger Operator установлен"
# В манифесте v1.51.0 sidecar kube-rbac-proxy берётся из gcr.io/kubebuilder, а этот реестр закрыт:
# образ не скачивается, и под оператора навсегда остаётся неготовым. Берём тот же образ из quay.io.
step 03-operator-patch "sidecar kube-rbac-proxy переключён на quay.io/brancz/kube-rbac-proxy:v0.13.1" \
  kubectl -n observability set image deployment/jaeger-operator kube-rbac-proxy=quay.io/brancz/kube-rbac-proxy:v0.13.1 \
  || fail "не удалось заменить образ sidecar"
if ! step 03-operator-ready "Jaeger Operator готов" kubectl -n observability wait --for=condition=Available \
  deployment/jaeger-operator --timeout=240s; then
  diag 03-operator-diag
  # Запасной вариант: sidecar только защищает метрики оператора, без него оператор работает.
  i="$(kubectl -n observability get deployment jaeger-operator \
       -o jsonpath='{range .spec.template.spec.containers[*]}{.name}{"\n"}{end}' | grep -n '^kube-rbac-proxy$' | cut -d: -f1)"
  if [ -n "${i}" ]; then
    step 03-operator-nosidecar "sidecar kube-rbac-proxy убран (запасной вариант)" \
      kubectl -n observability patch deployment jaeger-operator --type=json \
      -p "[{\"op\":\"remove\",\"path\":\"/spec/template/spec/containers/$((i - 1))\"}]"
  fi
  step 03-operator-ready2 "Jaeger Operator готов (повторная проверка)" kubectl -n observability wait \
    --for=condition=Available deployment/jaeger-operator --timeout=240s || { diag 03-operator-diag2; fail "Jaeger Operator не готов"; }
fi
# Вебхук оператора начинает принимать запросы чуть позже готовности пода — повторяем.
step 03-jaeger-instance "Jaeger simplest создан (k8s/jaeger-instance.yaml)" \
  retry 12 10 kubectl apply -f "${DIR}/k8s/jaeger-instance.yaml" || fail "экземпляр Jaeger не создан"
step 03-jaeger-ready "Jaeger simplest готов" bash -c '
  for i in $(seq 1 60); do kubectl get deployment simplest >/dev/null 2>&1 && break; sleep 5; done
  kubectl rollout status deployment/simplest --timeout=300s && kubectl get svc' || { diag 03-jaeger-diag; fail "Jaeger simplest не готов"; }

# ---------------------------------------------------------------------------------------
say "4. Сборка образов и деплой сервисов"
step 04-build-a "образ service-a собран" minikube -p "${PROFILE}" image build -t service-a:latest "${DIR}/services/service-a/" \
  || fail "сборка service-a"
step 04-build-b "образ service-b собран" minikube -p "${PROFILE}" image build -t service-b:latest "${DIR}/services/service-b/" \
  || fail "сборка service-b"
step 04-deploy "сервисы развёрнуты (k8s/services.yaml)" bash -c "
  kubectl delete deployment service-a service-b --ignore-not-found --wait=true &&
  kubectl apply -f '${DIR}/k8s/services.yaml' &&
  kubectl rollout status deployment/service-a --timeout=180s &&
  kubectl rollout status deployment/service-b --timeout=180s &&
  kubectl get pods -o wide" || { diag 04-deploy-diag; fail "сервисы не запустились"; }

# ---------------------------------------------------------------------------------------
say "5. Вызов service-a, который вызывает service-b (команда из README)"
# Самый новый под service-a (под от прошлого запуска может ещё завершаться).
POD="$(kubectl get pods -l app=service-a --sort-by=.metadata.creationTimestamp -o jsonpath='{.items[-1:].metadata.name}')"
: > "${LOG}/05-calls.log"
for i in 1 2 3; do
  out="$(kubectl exec "${POD}" -- wget -qO- http://service-a:8080 2>&1)"
  echo "${out}" | tee -a "${LOG}/05-calls.log"
done
grep -q '"trace_id"' "${LOG}/05-calls.log" || fail "service-a не ответил (.logs/05-calls.log)"
result "[OK]   3 вызова выполнены, ответы в .logs/05-calls.log"

# ---------------------------------------------------------------------------------------
say "6. Проверка трейса в Jaeger"
kubectl port-forward svc/simplest-query 16686:16686 > "${LOG}/06-port-forward.log" 2>&1 &
PF=$!
trap 'kill ${PF} 2>/dev/null' EXIT
retry 20 2 curl -sf -o /dev/null http://localhost:16686/ > /dev/null || fail "Jaeger UI недоступен на localhost:16686"
sleep 10   # спаны отправляются пачками раз в 5 секунд
curl -sf "http://localhost:16686/api/traces?service=service-a&limit=20&lookback=1h" -o "${LOG}/06-traces.json" \
  || fail "не удалось получить трейсы из Jaeger API"
TRACE_ID="$(python3 - "${LOG}/06-traces.json" "${DIR}/jaeger-trace.json" <<'PY'
import json, sys
data = json.load(open(sys.argv[1]))["data"]
best = None
for t in data:
    services = {t["processes"][s["processID"]]["serviceName"] for s in t["spans"]}
    if {"service-a", "service-b"} <= services:
        best = t
        break
if not best:
    sys.exit(1)
names = sorted((best["processes"][s["processID"]]["serviceName"], s["operationName"]) for s in best["spans"])
json.dump(best, open(sys.argv[2], "w"), ensure_ascii=False, indent=2)
print(best["traceID"])
for svc, op in names:
    print(f"    {svc}: {op}", file=sys.stderr)
PY
)" 2> "${LOG}/06-trace-spans.txt" || fail "в Jaeger нет трейса, где есть и service-a, и service-b (.logs/06-traces.json)"
result "[OK]   трейс ${TRACE_ID}: спаны обоих сервисов в одном трейсе"
cat "${LOG}/06-trace-spans.txt" | tee -a "${SUMMARY}"
result "        JSON трейса сохранён в Task3/jaeger-trace.json"

# ---------------------------------------------------------------------------------------
say "7. Скриншоты Jaeger UI"
TRACE_URL="http://localhost:16686/trace/${TRACE_ID}"
SEARCH_URL="http://localhost:16686/search?service=service-a&limit=20&lookback=1h"
if [ -x "${CHROME}" ]; then
  PROFILE_DIR="$(mktemp -d)"
  shot() {
    "${CHROME}" --headless=new --disable-gpu --hide-scrollbars --no-first-run --user-data-dir="${PROFILE_DIR}" \
      --window-size=1600,900 --force-device-scale-factor=2 --virtual-time-budget=20000 \
      --screenshot="$1" "$2" >> "${LOG}/07-chrome.log" 2>&1
  }
  shot "${DIR}/jaeger-trace.png" "${TRACE_URL}" && shot "${DIR}/jaeger-search.png" "${SEARCH_URL}"
  if [ -s "${DIR}/jaeger-trace.png" ]; then
    result "[OK]   скриншоты: Task3/jaeger-trace.png, Task3/jaeger-search.png"
  else
    result "[FAIL] Chrome не сделал скриншот (.logs/07-chrome.log)"
  fi
  rm -rf "${PROFILE_DIR}"
else
  result "[INFO] Google Chrome не найден — откройте ${TRACE_URL} и сохраните скриншот как Task3/jaeger-trace.png"
fi

say "Готово. Кластер ${PROFILE} оставлен запущенным."
echo "  Jaeger UI вручную: kubectl --context ${PROFILE} port-forward svc/simplest-query 16686:16686"
echo "  Удалить кластер:   minikube delete -p ${PROFILE}"
