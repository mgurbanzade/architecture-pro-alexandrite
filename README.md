# architecture-pro-alexandrite

Проектная работа шестого спринта: компания «Александрит», производство ювелирных украшений на заказ (онлайн-магазин, CRM, MES).

| Задание | Решение | Дополнительные материалы |
| :-- | :-- | :-- |
| 1. Анализ, идентификация проблем и решений, планирование | [Task1/Планирование_анализ, идентификация проблем и поиск решений.md](Task1/Планирование_анализ,%20идентификация%20проблем%20и%20поиск%20решений.md) | Целевая архитектура через 6 месяцев: [PNG](Task1/target-architecture-6m.png), [draw.io](Task1/target-architecture-6m.drawio) |
| 2. Мониторинг | [Task2/Выбор и настройка мониторинга в системе.md](Task2/Выбор%20и%20настройка%20мониторинга%20в%20системе.md) | — |
| 3. Трейсинг | [Task3/Архитектурное решение по трейсингу.md](Task3/Архитектурное%20решение%20по%20трейсингу.md) | Схемы: [трейсинг](Task3/tracing-architecture.png) ([draw.io](Task3/tracing-architecture.drawio)), [мониторинг прохождения заказа и алертинг](Task3/tracing-alerting-architecture.png) ([draw.io](Task3/tracing-alerting-architecture.drawio)) |
| 3.1. Трейсинг с OpenTelemetry и Jaeger | [Task3/README.md](Task3/README.md) | Сервисы `Task3/services`, манифесты `Task3/k8s`, скриншот [Task3/jaeger-trace.png](Task3/jaeger-trace.png) |
| 4. Логирование | [Task4/Архитектурное решение по логированию.md](Task4/Архитектурное%20решение%20по%20логированию.md) | Схема: [PNG](Task4/logging-architecture.png), [draw.io](Task4/logging-architecture.drawio) |
| 5. Кеширование | [Task5/Архитектурное решение по кешированию.md](Task5/Архитектурное%20решение%20по%20кешированию.md) | Диаграммы последовательности: [Write-Through](Task5/diagrams/sequence-write-through.png), [Cache-Aside](Task5/diagrams/sequence-cache-aside.png) |

На схемах C4: красным — новые компоненты и связи (в задании 3 красная рамка — системы, покрытые трейсингом), зелёным — дополнительное задание 3. На схеме задания 1 новое выделено оранжевым.
