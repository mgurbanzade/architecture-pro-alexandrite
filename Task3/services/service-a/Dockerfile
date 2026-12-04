# Alpine: в образе есть busybox wget, им вызывают сервис из README (kubectl exec ... wget).
FROM python:3.12-alpine
WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
COPY app.py .
# Права на чтение для непривилегированного пользователя: COPY сохраняет права файла с хоста.
RUN chmod 644 app.py && adduser -D -u 10001 app
USER 10001
EXPOSE 8080
CMD ["python", "app.py"]
