# Доска объявлений(Kubernetes)

[![hexlet-check](https://github.com/AleksVedenyev/devops-engineer-from-scratch-project-319/actions/workflows/hexlet-check.yml/badge.svg)](https://github.com/AleksVedenyev/devops-engineer-from-scratch-project-319/actions)

Разверните приложение в Managed Kubernetes в облаке. Кластер описывается в Terraform, приложение выкатывается Helm-чартом, а метрики, логи и секреты подключаются к кластеру.

## Инфраструктура проекта в Yandex Cloud (Terraform)

Terraform-конфигурация для приложения. Создаёт:

- **VPC**: сеть, три подсети (мастер, ноды, PostgreSQL), NAT-шлюз, таблицу маршрутизации и security group;
- **Managed Kubernetes**: кластер и группу из одной worker-ноды, сервисные аккаунты для кластера и нод;
- **Managed PostgreSQL**: кластер из одного хоста без публичного IP, база и пользователь;
- **Object Storage**: bucket для приложения, сервисный аккаунт и статический ключ доступа;
- **Lockbox**: секрет с параметрами приложения (БД и S3).

Вся конфигурация лежит в каталоге [`terraform/`](terraform/). Состояние Terraform хранится в Object Storage и в репозиторий не попадает.

## Требования к рабочей системе

- Linux, macOS или Windows с WSL2
- [Terraform](https://developer.hashicorp.com/terraform/install) **>= 1.11** (нужна опция `use_lockfile` в S3-бэкенде)
- [Yandex Cloud CLI (`yc`)](https://yandex.cloud/ru/docs/cli/quickstart#install)
- [Helm](https://helm.sh/docs/intro/install/) >= 3.8.0 (нужна поддержка `oci://`) для установки Prometheus Operator и Fluent Bit
- `make`
- `kubectl` для работы с кластером после создания
- `envsubst` (входит в пакет `gettext`) для подстановки значений в шаблоны манифестов
- Аккаунт в Yandex Cloud с созданными облаком и каталогом и правами на создание ресурсов (`admin` на каталог либо набор ролей на сеть, Kubernetes, PostgreSQL, Object Storage, Lockbox и IAM)

> Если `registry.terraform.io` недоступен, используйте [зеркало Яндекса](https://yandex.cloud/ru/blog/posts/2022/03/terraform-and-packer). Создайте файл `~/.terraformrc`:
>
> ```hcl
> provider_installation {
>   network_mirror {
>     url     = "https://terraform-mirror.yandexcloud.net/"
>     include = ["registry.terraform.io/*/*"]
>   }
>   direct {
>     exclude = ["registry.terraform.io/*/*"]
>   }
> }
> ```

## Подготовка (выполняется один раз)

### 1. Настройка и аутентификация `yc`

```bash
yc init
```

Команда запросит авторизацию, облако, каталог и зону по умолчанию (`ru-central1-a`).

### 2. Бакет для состояния Terraform

Бэкенд должен существовать до `terraform init`, поэтому его создают вручную. Имя бакета должно совпадать со значением `bucket` в `terraform/backend.tf`.

```bash
# сервисный аккаунт для доступа Terraform к состоянию
yc iam service-account create --name tf-backend-sa

# роль на каталог (подставьте свои значения)
yc resource-manager folder add-access-binding <folder-id> \
  --role storage.editor \
  --subject serviceAccount:<tf-backend-sa-id>

# статический ключ: сохраните key_id и secret, secret показывается один раз
yc iam access-key create --service-account-name tf-backend-sa

# сам бакет
yc storage bucket create --name <имя-бакета-из-backend.tf>
```

### 3. Конфигурационные файлы

#### Идентификаторы облака и каталога

`terraform/terraform.tfvars` лежит в репозитории: идентификаторы не являются учётными данными. Перед первым запуском укажите в нём свои значения:

```hcl
yc_cloud_id  = "<cloud-id>"
yc_folder_id = "<folder-id>"
```

Узнать значения можно командами `yc config get cloud-id` и `yc config get folder-id`. Terraform подхватывает `terraform.tfvars` автоматически, поэтому в командах `make` флаг `-var-file` не нужен.

### 4. Файлы с секретами

#### Доступы к бэкенду состояния

Файл указан в `.gitignore` (маска `secret.*`) и не должен попадать в репозиторий.


`terraform/secret.backend.tfvars` — доступ к бакету состояния:

```hcl
key        = "terraform.tfstate"      # путь к файлу состояния внутри бакета
access_key = "<key_id из шага 2>"
secret_key = "<secret из шага 2>"
```

Шаблон лежит в `terraform/example.secret.backend.tfvars`.

### 5. Токен для провайдера Yandex

Провайдер берёт IAM-токен из переменной окружения `YC_TOKEN`.

Рекомендуется (в том числе самим Яндексом) работать не от личного аккаунта, а от **сервисного аккаунта через имперсонацию**: у Terraform остаются только явно выданные права, а долгоживущие ключи сервисного аккаунта создавать не нужно.

Подготовка (один раз):

1. Создайте сервисный аккаунт для Terraform (например, `tf-sa`) и выдайте ему на каталог роли, достаточные для создания всех ресурсов проекта. Конфигурация создаёт сервисные аккаунты и назначает роли, поэтому потребуются и права на управление доступом (например, `admin` на каталог).
2. Выдайте своему пользователю роль `iam.serviceAccounts.tokenCreator` на этот сервисный аккаунт.

Получение токена от имени сервисного аккаунта:

```bash
export YC_TOKEN=$(yc iam create-token --impersonate-service-account-id <tf-sa-id>)
```

Токен живёт ограниченное время, поэтому при ошибках аутентификации просто получите новый.

> Для быстрых экспериментов можно использовать токен личного аккаунта: `yc iam create-token`. Для постоянной работы лучше имперсонация.

## Работа с инфраструктурой

Все команды выполняются из корня репозитория:

| Команда | Что делает |
|---------|-----------|
| `make init` | Инициализация проекта и бэкенда (`-backend-config=secret.backend.tfvars`) |
| `make format` | Форматирование `.tf`-файлов (`terraform fmt`) |
| `make validate` | Проверка конфигурации (`terraform validate`) |
| `make plan` | План изменений |
| `make apply` | Применение изменений |
| `make output` | Вывод значений outputs |
| `make destroy` | Удаление всей инфраструктуры |
| `make prometheus-install` | Установка Prometheus Operator (Helm) с записью метрик в Monium |
| `make monitoring-deploy` | Service и ServiceMonitor для метрик приложения, правила алертов |
| `make logging-install` | Установка Fluent Bit для отправки логов подов в Monium Logs |

Типичный порядок:

```bash
export YC_TOKEN=$(yc iam create-token --impersonate-service-account-id <tf-sa-id>)
make init
make validate
make plan
make apply
```

Создание кластера Kubernetes и PostgreSQL занимает несколько минут.

### Удаление

```bash
make destroy
```

Бакет состояния и сервисный аккаунт `tf-backend-sa` из шага 2 создавались вручную и удаляются вручную.

## Outputs

| Output | Описание | Чувствительный |
|--------|----------|:--:|
| `k8s_cluster_id` | ID кластера Kubernetes | нет |
| `k8s_node_group_id` | ID группы нод | нет |
| `cluster_endpoint` | Внешний адрес API кластера | да |
| `cluster_ca_certificate` | CA-сертификат кластера | да |
| `db_connection_string` | JDBC-строка подключения к PostgreSQL | да |
| `s3_bucket` | Имя bucket приложения | нет |
| `s3_access_key` | Access key для S3 | да |
| `s3_secret_key` | Secret key для S3 | да |
| `lockbox_app_secret_id` | ID секрета Lockbox с параметрами приложения | нет |
| `lockbox_monitoring_secret_id` | ID секрета Lockbox с API-ключом для записи метрик | нет |
| `lockbox_logging_secret_id` | ID секрета Lockbox с API-ключом для доставки логов | нет |

Значения с пометкой «чувствительный» не печатаются в списке `make output`. Получить конкретное значение:

```bash
cd terraform
terraform output -raw db_connection_string
terraform output -raw s3_secret_key
```

## Доступ к кластеру Kubernetes (kubeconfig)

Токен в outputs не выдаётся, так как он недолговечен. Вместо этого kubeconfig формируется через `yc`, который сам подставляет актуальный токен:

```bash
yc managed-kubernetes cluster get-credentials \
  $(cd terraform && terraform output -raw k8s_cluster_id) --external

kubectl get nodes
```

Адрес API и CA-сертификат кластера также доступны в outputs `cluster_endpoint` и `cluster_ca_certificate`, если нужно собрать kubeconfig вручную.

## PostgreSQL: параметры подключения

| Параметр | Значение |
|----------|----------|
| Хост | FQDN хоста `pg-host-a` (см. `db_connection_string`) |
| Порт | `6432` (пулер соединений) |
| База данных | `app-db` |
| Пользователь | `app` |
| Пароль | генерируется `random_password`, хранится в Lockbox (`SPRING_DATASOURCE_PASSWORD`) |
| SSL | `sslmode=require` (включён в строку подключения) |

Публичного IP у БД нет. Входящие подключения на порт 6432 разрешены только из подсети нод Kubernetes, то есть из подов кластера. С рабочей машины напрямую подключиться нельзя.

## Lockbox

Секрет `app-secret` содержит параметры приложения. ID секрета доступен в output `lockbox_app_secret_id`.

| Ключ | Содержимое |
|------|-----------|
| `SPRING_DATASOURCE_URL` | JDBC-строка подключения |
| `SPRING_DATASOURCE_USERNAME` | Пользователь БД |
| `SPRING_DATASOURCE_PASSWORD` | Пароль БД |
| `STORAGE_S3_ACCESSKEY` | Access key для S3 |
| `STORAGE_S3_SECRETKEY` | Secret key для S3 |

Посмотреть значение (нужны права на чтение секрета):

```bash
yc lockbox payload get \
  --id $(cd terraform && terraform output -raw lockbox_app_secret_id) \
  --key SPRING_DATASOURCE_PASSWORD
```

Для мониторинга и логирования созданы ещё два секрета, каждый с одним API-ключом сервисного аккаунта:

| Секрет | Ключ | Для чего |
|--------|------|----------|
| `monitoring-secret` | `MONITORING_API_KEY` | Prometheus пишет метрики в workspace Monium |
| `logging-secret` | `LOGGING_API_KEY` | Fluent Bit пишет логи в Monium Logs |

## Деплой приложения в Kubernetes

Манифесты лежат в каталоге `k8s/`:

Значения для ConfigMap и Secret в репозитории не хранятся. Шаблоны `*.tpl` содержат плейсхолдеры `${...}`, а реальные значения берутся из Lockbox и outputs Terraform в момент деплоя, подставляются через `envsubst` и передаются в `kubectl apply` через pipe, на диск результат не пишется. Из-за расширения `.tpl` команда `kubectl apply -f k8s/` шаблоны не применит, используйте `make`-цели ниже.

Образ приложения: `aleksved/project-devops-deploy:latest` (Docker Hub).

### Предварительные условия

1. Инфраструктура создана (`make apply`).
2. Получен kubeconfig (см. раздел «Доступ к кластеру Kubernetes»).
3. У пользователя есть право читать секрет Lockbox (например, роль `lockbox.payloadViewer`).

### Деплой

```bash
make k8s-deploy
```

Цель последовательно выполняет:

1. `kubectl apply -f k8s/app-namespace.yml`: создаёт namespace `app`;
2. `make configmap`: формирует ConfigMap из шаблона и применяет его;
3. `make secret`: формирует Secret из шаблона и применяет его;
4. `kubectl apply -f k8s/app-deployment.yml` и `kubectl apply -f k8s/app-service.yml`;
5. `kubectl rollout status deployment/app-deployment`: ждёт, пока поды станут Ready.

Порядок важен: ConfigMap и Secret должны существовать до того, как поды Deployment попытаются их подключить.

| Команда | Что делает |
|---------|-----------|
| `make k8s-deploy` | Полный выкат: namespace, ConfigMap, Secret, Deployment, Service |
| `make configmap` | Применить только ConfigMap (значения из Lockbox и outputs Terraform) |
| `make secret` | Применить только Secret (значения из Lockbox) |
| `make rollout` | Перезапустить Deployment по стратегии RollingUpdate |
| `make port-forward` | Временный доступ к приложению: `localhost:8080` |

### Проверка

```bash
# поды в состоянии Running и Ready 1/1
kubectl -n app get pods

# ожидание завершения выката
kubectl -n app rollout status deployment/app-deployment

# логи приложения
kubectl -n app logs deployment/app-deployment

# временный доступ к приложению с рабочей машины (команда работает, пока не нажать Ctrl+C)
make port-forward
# в браузере http://localhost:8080 или в другом терминале:
curl -I http://localhost:8080
```

Состояние приложения на служебном порту (его пробы используют readiness и liveness):

```bash
kubectl -n app port-forward deployment/app-deployment 9090:9090
# в другом терминале:
curl http://localhost:9090/actuator/health
```

### Обновление

- **Новый образ.** Для тега `latest` по умолчанию действует `imagePullPolicy: Always`, поэтому `make rollout` перезапускает поды и они скачивают свежий образ.
- **Изменение конфигурации.** Поды читают ConfigMap и Secret через `envFrom` при старте, поэтому после `make configmap` или `make secret` нужен `make rollout`.

## Мониторинг и логирование (Yandex Monium)

Метрики приложения собирает Prometheus в кластере и записывает их (remote write) в workspace Managed Service for Prometheus в Monium. Системные метрики узлов направляются в Monium автоматически. Логи подов собирает Fluent Bit и отправляет в Monium Logs. Дашборд и алерты находятся в Monium.

> Cloud Logging с 22 октября 2026 года закрыт для новых клиентов, поэтому логи собираются в Monium Logs.

### Что чем создаётся

| Компонент | Как создаётся | Где описан |
|-----------|---------------|------------|
| Сервисные аккаунты и API-ключи (метрики, логи) | Terraform | `terraform/iam.tf` |
| Секреты с ключами в Lockbox | Terraform | `terraform/lockbox.tf` |
| Prometheus workspace | **вручную** в Monium (один раз) | ID в переменной `PROM_WORKSPACEID` в `Makefile` |
| Prometheus Operator (Helm) | `make prometheus-install` | `k8s/monitoring/prometheus-values.yml` |
| Service и ServiceMonitor приложения | `make monitoring-deploy` | `k8s/app-metrics-service.yml`, `k8s/app-servicemonitor.yml` |
| Правила алертов | `make monitoring-deploy` | `k8s/app-alerts.yml` |
| Fluent Bit (Helm) | `make logging-install` | переменные `FLUENT_*` в `Makefile` |
| Конфигурация Alertmanager | **вручную** в UI Monium | `k8s/monitoring/alert-configuration.yml` |
| Дашборд | **вручную** в UI Monium | `k8s/monitoring/dashboards/app-overview.json` |

Workspace, конфигурация Alertmanager и дашборд в проекте не автоматизированы, ниже описано, как создать их руками.

### Предварительные условия

1. Инфраструктура создана (`make apply`): вместе с ней появляются сервисные аккаунты, API-ключи и секреты Lockbox.
2. Приложение развернуто (`make k8s-deploy`), kubeconfig получен.
3. У пользователя есть право читать секреты Lockbox (`lockbox.payloadViewer`).
4. В Monium создан workspace для Prometheus: **Monium → Managed Service for Prometheus → Создать workspace**. Его ID укажите в `PROM_WORKSPACEID` в `Makefile`.
5. В Monium создан канал уведомлений (в нашем случае e-mail с именем `Email_notification`). Это имя используется в конфигурации Alertmanager.

### 1. Метрики

```bash
make prometheus-install
make monitoring-deploy
```

Порядок важен: CRD для ServiceMonitor и PrometheusRule создаёт Helm-чарт, поэтому `monitoring-deploy` запускается после `prometheus-install`.

`make prometheus-install`:

- берёт API-ключ из Lockbox (`monitoring-secret`) и передаёт его в чарт; чарт сам создаёт Secret для remote write в своём namespace;
- ставит Yandex-версию `kube-prometheus-stack` релизом `prometheus` в namespace `prometheus-operator-space` (не в `default`);
- применяет `k8s/monitoring/prometheus-values.yml`: Grafana отключена (дашборды в Monium), отключён скрейп etcd, scheduler, controller-manager и kube-proxy (в Managed Kubernetes они недоступны), Prometheus подхватывает ServiceMonitor и PrometheusRule с любыми labels, локальное хранение 6 часов (основное хранилище Monium).

`make monitoring-deploy` применяет:

- `app-metrics-service.yml`: Service типа ClusterIP на служебный порт приложения 9090. Эндпоинт `/actuator/prometheus` доступен только внутри кластера;
- `app-servicemonitor.yml`: ServiceMonitor, который говорит Prometheus скрейпить этот Service каждые 30 секунд;
- `app-alerts.yml`: правила алертов (см. ниже).

Какие метрики собираются:

| Что | Источник |
|-----|----------|
| CPU и память подов | cAdvisor (kubelet) |
| Число реплик, рестарты подов | kube-state-metrics |
| RPS, latency, 5xx | Micrometer: `http_server_requests_seconds_*` |
| Состояние узлов | Monium |

Проверка:

```bash
kubectl get pods -n prometheus-operator-space
kubectl get servicemonitor -n app
kubectl get svc -n prometheus-operator-space    # найдите сервис Prometheus
kubectl port-forward -n prometheus-operator-space svc/prometheus-kube-prometheus-prometheus 9091:9090
```

Откройте `http://localhost:9091/targets`: target приложения (`serviceMonitor/app/...`) должен быть в состоянии UP. Данные в Monium: **Metrics → источник Prometheus → ваш workspace**, запрос `up{namespace="app"}`.

### 2. Логи

```bash
make logging-install
```

Цель берёт API-ключ из Lockbox (`logging-secret`) и ставит Fluent Bit в namespace `fluent-bit-monium`. Параметры:

| Параметр | Значение |
|----------|----------|
| `monium.projectId` | `folder__<folder-id>`: проект Monium создаётся для каталога автоматически. В `Makefile` указан каталог этого проекта, при развёртывании у себя замените его на свой |
| `monium.cluster` | `default` |
| `monium.namespaces` | `{app}`: логи собираются только из namespace `app`; фильтр сбора |

Просмотр логов: **Monium → Explore → Logs**, запрос:

```
project = folder__<folder-id>, cluster = default, service = app
```

Каждый namespace отображается как сервис Monium, поэтому `service = app` выбирает логи приложения. Для фильтрации по уровню или другим полям логи приложения должны быть в JSON.

**Хранение логов:** срок хранения в Monium Logs фиксированный, 31 день, и настроить его нельзя.

### 3. Алерты

Правила описаны в `k8s/app-alerts.yml` (PrometheusRule) и применяются через `make monitoring-deploy`:

| Алерт | Условие | Severity |
|-------|---------|----------|
| `AppHigh5xxRate` | доля ответов 5xx больше 5% в течение 5 минут | critical |
| `AppHighLatency` | средняя latency больше 1 с в течение 5 минут | warning |
| `AppPodRestarting` | контейнер перезапускался за последние 15 минут | warning |
| `AppReplicasUnavailable` | доступно меньше 2 реплик в течение 5 минут | critical |
| `AppMetricaTargetDown` | Prometheus не может собрать метрики приложения в течение 2 минут | critical |

Правила попадают в workspace и видны во вкладке управления правилами.

#### Конфигурация Alertmanager (вручную)

Alertmanager работает в Monium, и конфигурация загружается в UI вручную:

1. **Monium → Managed Service for Prometheus → ваш workspace → вкладка «Alert manager configuration»**.
2. Загрузите файл `k8s/monitoring/alert-configuration.yml`.
3. Убедитесь, что канал уведомлений `Email_notification` существует: на него ссылается получатель `notify`.

Что делает конфигурация:

- алерты группируются по `alertname` и `cluster`;
- первое уведомление отправляется через 30 секунд (`group_wait`), следующие по тому же набору через 5 минут (`group_interval`), повтор неустранённого алерта каждые 3 часа (`repeat_interval`);
- алерты с `severity="none"` уходят в пустой получатель `null` и никуда не отправляются, это удобно для тестовых правил;
- все остальные алерты отправляются в канал `Email_notification`.

При изменении файла загрузите его в UI заново.

### 4. Дашборд (вручную)

Дашборды создан в UI Monium, а их описание в формате JSON сохранено в репозитории: `k8s/monitoring/dashboards/app-overview.json и nodes-overview.json`. Terraform-ресурс `yandex_monitoring_dashboard` для этого не подходит: после импорта в нём остаются только позиции виджетов без графиков.

**Как воссоздать дашборд из репозитория:**

1. В Monium откройте **Дашборды → Создать дашборд**.
2. Откройте вкладку **JSON**.
3. Вставьте содержимое `k8s/monitoring/dashboards/app-overview.json` и сохраните.

В JSON указаны `workspaceId` и `dataSourceId` текущего workspace. Для другого workspace замените их: `workspaceId` берётся со страницы workspace, а `dataSourceId` проще всего получить так: добавьте в новый дашборд любой график с источником Prometheus и скопируйте значение из вкладки JSON.

**Как сохранить изменения:** после правок в UI скопируйте JSON из этой же вкладки и перезапишите файл в репозитории.

### Удаление

`make destroy` удаляет сервисные аккаунты, ключи, секреты, кластеры и всю инфораструктуру, которая была создана через Terraform.

Вручную в Monium удаляются: workspace Prometheus, дашборд и канал уведомлений.

## Безопасность

- Состояние Terraform хранится только в Object Storage и не коммитится. Оно содержит пароль БД и ключи S3, поэтому доступ к бакету состояния должен быть ограничен.
- Файлы `secret.*` исключены из git через `.gitignore`.
- В репозитории лежит `terraform.tfvars` с идентификаторами облака и каталога. Это не учётные данные: без токена они доступа не дают.
- Файл `.terraform.lock.hcl` коммитится, чтобы версии провайдеров были воспроизводимы.
- Сервисному аккаунту нод роли не назначены: образы для приложения берутся из публичного Docker Hub, а не из Yandex Container Registry.
- API-ключи для метрик и логов выданы отдельным сервисным аккаунтам с минимальными правами (запись метрик и запись логов), хранятся в Lockbox и в репозиторий не попадают. Helm сохраняет значения релиза в Secret кластера, поэтому доступ к namespace `prometheus-operator-space` и `fluent-bit-monium` должен быть ограничен.
- Служебный порт приложения (9090, `/actuator`) наружу не публикуется: метрики скрейпятся через отдельный Service типа ClusterIP.
- Секретные значения для Kubernetes в репозитории не хранятся: Secret формируется из Lockbox в момент деплоя. Внутри кластера Secret хранится в base64 (это не шифрование), поэтому доступ к namespace `app` должен быть ограничен.
