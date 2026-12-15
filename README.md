# Доска объявлений(Kubernetes)

[![hexlet-check](https://github.com/AleksVedenyev/devops-engineer-from-scratch-project-319/actions/workflows/hexlet-check.yml/badge.svg)](https://github.com/AleksVedenyev/devops-engineer-from-scratch-project-319/actions)

Разверните приложение в Managed Kubernetes в облаке. Кластер описывается в Terraform, приложение выкатывается Helm-чартом, а метрики, логи и секреты подключаются к кластеру.

## Ссылка на репозиторий приложения

- https://github.com/AleksVedenyev/project-devops-deploy

## Ссылка на задеплоенное приложение

- http://89.169.158.129

## Инфраструктура проекта в Yandex Cloud (Terraform)

Terraform-конфигурация для приложения. Создаёт:

- **VPC**: сеть, три подсети (мастер, ноды, PostgreSQL), NAT-шлюз, таблицу маршрутизации и security group;
- **Managed Kubernetes**: кластер и группу из двух worker-нод, сервисные аккаунты для кластера и нод;
- **Managed PostgreSQL**: кластер из одного хоста без публичного IP, база и пользователь;
- **Object Storage**: bucket для приложения, сервисный аккаунт и статический ключ доступа;
- **Lockbox**: секрет с параметрами приложения (БД и S3).

Вся конфигурация лежит в каталоге [`terraform/`](terraform/). Состояние Terraform хранится в Object Storage и в репозиторий не попадает.

## Требования к рабочей системе

- Linux, macOS или Windows с WSL2
- [Terraform](https://developer.hashicorp.com/terraform/install) **>= 1.11** (нужна опция `use_lockfile` в S3-бэкенде)
- [Yandex Cloud CLI (`yc`)](https://yandex.cloud/ru/docs/cli/quickstart#install)
- [Helm](https://helm.sh/docs/intro/install/) >= 3.8.0 (нужна поддержка `oci://`) для деплоя приложения (Helm-чарт), установки Prometheus Operator и Fluent Bit
- `make`
- `kubectl` для работы с кластером после создания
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
bucket     = "имя бакета, должно быть уникальным в рамках всего S3"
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
| `make logging-install` | Установка Fluent Bit для отправки логов подов в Monium Logs |
| `make lint` | Проверка Helm-чарта приложения (`helm lint`) |
| `make template` | Рендер манифестов чарта без установки (`helm template`) |
| `make eso-install` | Установка External Secrets Operator (Helm) и применение `ClusterSecretStore` из `k8s/eso/secret-store.yaml` |
| `make helm-deploy` | Деплой приложения: имя бакета и ID секрета Lockbox из Terraform передаются в `helm upgrade --install` |
| `make uninstall` | Удаление релиза приложения (`helm uninstall`) |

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

## Порядок развёртывания

Команды зависят друг от друга: чарт приложения создаёт `ExternalSecret`, `ServiceMonitor` и `PrometheusRule`, поэтому ESO и Prometheus Operator должны быть установлены раньше него. Выполняйте шаги по порядку, подробности по каждому описаны в разделах ниже.

| № | Команда | Что появляется | Зачем нужен до следующих шагов |
|---|---------|----------------|--------------------------------|
| 1 | `make apply` | кластер, БД, bucket, секреты Lockbox | основа для всего остального |
| 2 | `yc managed-kubernetes cluster get-credentials ... --external` | kubeconfig | нужен для всех команд `kubectl` и `helm` (см. «Доступ к кластеру Kubernetes») |
| 3 | `make eso-install` | External Secrets Operator и `ClusterSecretStore` | без хранилища `ExternalSecret` из чарта не синхронизируется, и поды не получат Secret |
| 4 | `make prometheus-install` | Prometheus Operator, CRD `ServiceMonitor` и `PrometheusRule`, namespace `prometheus-operator-space` | без CRD установка чарта завершится ошибкой |
| 5 | `make helm-deploy` | приложение, ExternalSecret, ServiceMonitor, алерты | требует шагов 3 и 4 |
| 6 | `make logging-install` | Fluent Bit | не зависит от остальных, выполняется в любой момент после шага 2 |

Шаги 3 и 4 независимы друг от друга, их можно менять местами.

Что делается вручную один раз до этого порядка: бакет состояния Terraform и токен (раздел «Подготовка»), ключ сервисного аккаунта для ESO (`secret.eso-sa-key.json`), workspace Prometheus в Monium и канал уведомлений (раздел «Мониторинг и логирование»).

Если `make helm-deploy` запущен раньше шагов 3–4, установите недостающее и повторите деплой. Если релиз при этом остался в статусе `failed` (`helm list -n app -a`), сначала выполните `make uninstall`.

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

## Управление секретами: External Secrets Operator

Секретные значения приложения хранятся только в Lockbox. В кластер их доставляет [External Secrets Operator](https://external-secrets.io/latest/) (ESO): он читает секрет Lockbox и создаёт обычный Kubernetes Secret, который приложение подключает через `envFrom`. В репозитории, в `values.yaml` и в `--set` секретов нет.

`ExternalSecret` берёт из секрета Lockbox ключи, перечисленные в `externalSecret.properties` (`values.yaml`), и складывает их в Secret `k8s-secret` в namespace приложения. ID секрета Lockbox передаётся при деплое из output `lockbox_app_secret_id`.

### Установка

```bash
make eso-install    # ESO и ClusterSecretStore
```

Это шаг 3 в разделе [«Порядок развёртывания»](#порядок-развёртывания). Он выполняется до `make helm-deploy`: `ClusterSecretStore` должен существовать до установки чарта приложения, иначе `ExternalSecret` не сможет синхронизироваться. Сам `ExternalSecret` создаётся чартом приложения.

Нюансы:

- Helm-чарт ESO получает ключ через `--set-file auth.json=./secret.eso-sa-key.json` и сам создаёт из него Secret `sa-creds` (ключ `key`) в namespace `eso`. Этот Secret единственный, который создаётся «вручную» из файла: ESO должен чем-то аутентифицироваться в Lockbox ещё до того, как сможет читать из него секреты.
- ESO поддерживает только авторизованный ключ сервисного аккаунта (JSON), API-ключ не подходит.
- Чарт ESO не создаёт `ClusterSecretStore`, поэтому он применяется отдельным манифестом `k8s/eso/secret-store.yaml`.

### Проверка

```bash
kubectl get pods -n eso                      # все поды Running
kubectl get clustersecretstore               # хранилище в статусе Valid / Ready
kubectl get externalsecret -n app            # STATUS SecretSynced, READY True
kubectl describe secret k8s-secret -n app    # имена ключей (значения не выводятся)
```

### Ротация значений

ESO сверяет Secret с последней версией секрета Lockbox раз в `refreshInterval` (по умолчанию 1 час). Приложение читает переменные окружения при старте контейнера, поэтому после обновления Secret поды нужно перезапустить. Автоматического перезапуска в проекте нет: перезапуск входит в процедуру. Rolling update (`maxUnavailable: 0`, две реплики, PDB) заменяет поды без простоя.

Ротируем S3-ключ приложения. Terraform выпускает новый ключ и записывает его в Lockbox новой версией секрета, ESO подтягивает эту версию в Secret `k8s-secret`, а после перезапуска поды начинают использовать новый ключ.

1. Перевыпустить ключ:

   ```bash
   cd terraform
   terraform apply -replace=yandex_iam_service_account_static_access_key.s3_app_key
   ```

   В плане должны быть замена ключа и новая версия секрета `app_secret_v1`.

2. Запустить синхронизацию:

   ```bash
   kubectl -n app annotate externalsecret prod-app-bulletin-board-secret force-sync=$(date +%s) --overwrite
   kubectl -n app get externalsecret          # LAST SYNC обновился, SecretSynced
   ```

   Повторите первую команду: хеш должен измениться. Значит, Secret обновился.

3. Перезапустить поды, чтобы они прочитали новое значение:

   ```bash
   kubectl -n app rollout restart deployment/prod-app-bulletin-board
   kubectl -n app rollout status deployment/prod-app-bulletin-board
   ```

4. Проверить, что простоя нет. Во время шага 3 в другом терминале:

   ```bash
   curl -I http://<EXTERNAL-IP>/
   ```

   Все ответы `200`. После выката проверьте, что приложение работает с S3 (например, загрузите файл через интерфейс).

Старый ключ удаляется сразу при `terraform apply`, поэтому до перезапуска (шаг 3) старые поды не смогут работать с S3, остальное приложение доступно.


## Деплой приложения в Kubernetes (Helm)

Приложение упаковано в Helm-чарт [`k8s/bulletin-board/`](k8s/bulletin-board/) и выкатывается одним релизом `prod-app` в namespace `app` (namespace создаётся при установке). Имя бакета и ID секрета Lockbox подставляются при деплое из outputs Terraform, а секретные значения чарт в кластер не передаёт: их синхронизирует External Secrets Operator.

Образ приложения: `aleksved/project-devops-deploy` (Docker Hub). Тег зафиксирован в `values.yaml` (`image.tag`, хеш коммита), поэтому разные ревизии релиза запускают разные версии образа и откат действительно меняет версию приложения.


| Шаблон | Ресурс |
|--------|--------|
| `deployment.yaml` | Deployment приложения |
| `service.yaml` | Service типа LoadBalancer: внешний IP, порт 80 → порт 8080 приложения |
| `service-metrics.yaml` | Service типа ClusterIP на служебный порт 9090 (метрики и пробы); наружу не публикуется |
| `config.yaml` | ConfigMap с несекретными параметрами приложения (профиль, бакет, регион и endpoint S3, порт management) |
| `external-secret.yaml` | ExternalSecret: синхронизирует из Lockbox Secret `k8s-secret` с параметрами БД и ключами S3 |
| `hpa.yaml` | HorizontalPodAutoscaler (2–3 реплики по CPU и памяти) |
| `pdb.yaml` | PodDisruptionBudget (минимум 1 доступный под) |
| `service-monitor.yaml` | ServiceMonitor: Prometheus скрейпит Service метрик |
| `alerts.yaml` | PrometheusRule с правилами алертов |

Ingress не используется: приложение одно, домена и HTTPS нет, поэтому трафик принимает Service типа LoadBalancer.

Включение необязательных ресурсов:

| Параметр | Что включает |
|----------|--------------|
| `autoscaling.enabled` | HPA |
| `podDisruptionBudget.enabled` | PDB |
| `serviceMonitor.enabled` | Service метрик, ServiceMonitor и PrometheusRule |

### Основные параметры `values.yaml`

| Параметр | Значение по умолчанию | Описание |
|----------|-----------------------|----------|
| `replicaCount` | `2` | Число реплик |
| `image.repository`, `image.tag` | `aleksved/project-devops-deploy`, хеш коммита | Образ приложения |
| `service.type`, `service.port` | `LoadBalancer`, `80` | Публикация приложения наружу |
| `metricsService.port` | `9090` | Служебный порт метрик |
| `autoscaling.*` | включён, 2–3 реплики, CPU и память 80% | Параметры HPA |
| `podDisruptionBudget.minAvailable` | `1` | Минимум доступных подов при обслуживании нод |
| `serviceMonitor.path`, `serviceMonitor.interval` | `/actuator/prometheus`, `30s` | Путь и период скрейпа |
| `prometheusOperator.releaseName` | `prometheus` | Значение метки `release`, по которой Prometheus находит ServiceMonitor и PrometheusRule |
| `resources` | requests 200m / 512Mi, limits 500m / 768Mi | Ресурсы пода |
| `configMap.*` | профиль `prod`, регион и endpoint S3, порт management; `storage_s3_bucket` пустой | Несекретные параметры приложения |
| `externalSecret.*` | интервал `1h`, `cluster-secret-store`, Secret `k8s-secret`; `remoteRefKey` пустой | Настройки ExternalSecret и список ключей Lockbox (`properties`) |

Имя бакета и ID секрета Lockbox (`externalSecret.remoteRefKey`) в `values.yaml` пустые намеренно: они подставляются при деплое из outputs Terraform. Значений секретов в чарте нет вообще, в `externalSecret.properties` перечислены только имена ключей.

### Предварительные условия

1. Инфраструктура создана (`make apply`).
2. Получен kubeconfig (см. раздел «Доступ к кластеру Kubernetes»).
3. Установлен External Secrets Operator и создан `ClusterSecretStore` (`make eso-install`): без них `ExternalSecret` не синхронизируется, и поды не получат Secret `k8s-secret`.
4. Установлен Prometheus Operator (`make prometheus-install`): чарт создаёт ServiceMonitor и PrometheusRule, а их CRD ставит Prometheus Operator. Без него установка чарта завершится ошибкой. Если мониторинг не нужен, отключите его: `--set serviceMonitor.enabled=false`.

Общая последовательность всех шагов описана в разделе [«Порядок развёртывания»](#порядок-развёртывания).

### Деплой

```bash
make lint          # проверка чарта
make template      # просмотр отрендеренных манифестов (имя бакета и ID секрета Lockbox пустые)
make helm-deploy   # установка или обновление релиза
```

### Переопределение values

Порядок приоритета, от низшего к высшему:

1. `values.yaml` чарта: значения по умолчанию;
2. файлы `-f <file>`: если их несколько, применяются слева направо, последний перекрывает предыдущие;
3. `--set` и `--set-string`: самый высокий приоритет, при совпадении ключей побеждает значение правее.

В проекте работают первый и третий уровни: `values.yaml` и `--set`, которые собирает `make helm-deploy`.

### Проверка

```bash
# релиз и его состояние
helm list -n <namespace>
helm status prod-app -n <namespace>

# поды в состоянии Running и Ready 1/1
kubectl -n <namespace> get pods

# внешний адрес приложения: колонка EXTERNAL-IP у Service типа LoadBalancer
kubectl -n <namespace> get svc

# приложение открывается по http://<EXTERNAL-IP>
curl -I http://<EXTERNAL-IP>

# логи приложения
kubectl -n <namespace> logs deployment/prod-app-bulletin-board

# временный доступ к приложению с рабочей машины (до Ctrl+C), http://localhost:8080
kubectl -n <namespace> port-forward deployment/prod-app-bulletin-board 8080:8080
```

Состояние приложения на служебном порту (его пробы используют readiness и liveness):

```bash
kubectl -n <namespace> port-forward deployment/prod-app-bulletin-board 9090:9090
# в другом терминале:
curl http://localhost:9090/actuator/health
```

### Обновление

- **Новая версия образа.** Измените `image.tag` в `values.yaml` и выполните `make helm-deploy`.
- **Изменение конфигурации.** Измените значение в `values.yaml` (или в источнике: Lockbox, Terraform) и выполните `make helm-deploy`. При изменении ConfigMap меняется аннотация `checksum/config` в pod template, и поды перезапускаются автоматически. Значения секретов (Secret `k8s-secret`) так не отслеживаются: после их обновления поды перезапускаются вручную, см. «Ротация значений» в разделе про External Secrets Operator.
- **Принудительный перезапуск без изменений:** `kubectl -n app rollout restart deployment/prod-app-bulletin-board`.

### История релизов и откат

Каждый `helm upgrade` создаёт новую ревизию релиза.

```bash
# список ревизий со статусом (в колонке REVISION номер ревизии)
helm history prod-app -n <namespace>

# откат на выбранную ревизию
helm rollback <release_name> <REVISION> -n <namespace> --wait
```

Что важно знать:

- откат не изменяет файлы в репозитории: Helm возвращает манифесты и значения выбранной ревизии, а откат сам оформляется как новая ревизия;
- команда `helm rollback` требует номер ревизии, поэтому в `Makefile` для неё нет отдельной цели: номер каждый раз определяется по `helm history`;
- версия образа определяется тегом, поэтому откат работает, когда в ревизиях указаны разные теги;
- после отката проверьте `kubectl -n app rollout status deployment/prod-app-bulletin-board`.

### Удаление

```bash
make uninstall
```

Цель удаляет релиз `prod-app` и все его ресурсы. Namespace `app` остаётся: Helm не удаляет namespace, созданный через `--create-namespace`.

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
| Service метрик и ServiceMonitor приложения | `make helm-deploy` (Helm-чарт приложения) | `k8s/bulletin-board/templates/service-metrics.yaml`, `service-monitor.yaml` |
| Правила алертов | `make helm-deploy` (Helm-чарт приложения) | `k8s/bulletin-board/templates/alerts.yaml` |
| Fluent Bit (Helm) | `make logging-install` | переменные `FLUENT_*` в `Makefile` |
| Конфигурация Alertmanager | **вручную** в UI Monium | `k8s/monitoring/alert-configuration.yml` |
| Дашборд | **вручную** в UI Monium | `k8s/monitoring/dashboards/app-overview.json` |

Workspace, конфигурация Alertmanager и дашборд в проекте не автоматизированы, ниже описано, как создать их руками.

### Предварительные условия

1. Инфраструктура создана (`make apply`): вместе с ней появляются сервисные аккаунты, API-ключи и секреты Lockbox.
2. Получен kubeconfig. Приложение разворачивается через `make helm-deploy` после `make prometheus-install` (см. [«Порядок развёртывания»](#порядок-развёртывания)).
3. У пользователя есть право читать секреты Lockbox (`lockbox.payloadViewer`).
4. В Monium создан workspace для Prometheus: **Monium → Managed Service for Prometheus → Создать workspace**. Его ID укажите в `PROM_WORKSPACEID` в `Makefile`.
5. В Monium создан канал уведомлений (в нашем случае e-mail с именем `Email_notification`). Это имя используется в конфигурации Alertmanager.

### 1. Метрики

```bash
make prometheus-install
```

Это шаг 4 в разделе [«Порядок развёртывания»](#порядок-развёртывания). Он выполняется до `make helm-deploy`: CRD для ServiceMonitor и PrometheusRule создаёт Helm-чарт Prometheus Operator, а чарт приложения эти ресурсы использует. Правила алертов создаются в namespace `prometheus-operator-space`, который тоже появляется при установке Prometheus. Метрики приложения начнут собираться после `make helm-deploy`.

`make prometheus-install`:

- берёт API-ключ из Lockbox (`monitoring-secret`) и передаёт его в чарт; чарт сам создаёт Secret для remote write в своём namespace;
- ставит Yandex-версию `kube-prometheus-stack` релизом `prometheus` в namespace `prometheus-operator-space` (не в `default`);
- применяет `k8s/monitoring/prometheus-values.yml`: Grafana отключена (дашборды в Monium), отключён скрейп etcd, scheduler, controller-manager и kube-proxy (в Managed Kubernetes они недоступны), Prometheus подхватывает ServiceMonitor и PrometheusRule с любыми labels, локальное хранение 6 часов (основное хранилище Monium).

Чарт приложения (`make helm-deploy`) при `serviceMonitor.enabled: true` создаёт:

- `service-metrics.yaml`: Service типа ClusterIP на служебный порт приложения 9090. Эндпоинт `/actuator/prometheus` доступен только внутри кластера;
- `service-monitor.yaml`: ServiceMonitor, который говорит Prometheus скрейпить этот Service каждые 30 секунд (параметры `serviceMonitor.path` и `serviceMonitor.interval`). Prometheus находит его по метке `release: prometheus` (параметр `prometheusOperator.releaseName`);
- `alerts.yaml`: правила алертов (см. ниже).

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

Правила описаны в `k8s/bulletin-board/templates/alerts.yaml` (PrometheusRule) и разворачиваются вместе с чартом приложения (`make helm-deploy`):

| Алерт | Условие | Severity |
|-------|---------|----------|
| `AppHigh5xxRate` | доля ответов 5xx больше 5% в течение 5 минут | critical |
| `AppHighLatency` | средняя latency больше 1 с в течение 5 минут | warning |
| `AppPodRestarting` | контейнер перезапускался за последние 15 минут | warning |
| `AppReplicasUnavailable` | доступно меньше 2 реплик в течение 5 минут | critical |
| `AppMetricsTargetDown` | Prometheus не может собрать метрики приложения в течение 2 минут | critical |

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

Дашборды созданы в UI Monium, а их описание в формате JSON сохранено в репозитории: `k8s/monitoring/dashboards/app-overview.json и nodes-overview.json`. Terraform-ресурс `yandex_monitoring_dashboard` для этого не подходит: после импорта в нём остаются только позиции виджетов без графиков.

**Как воссоздать дашборд из репозитория:**

1. В Monium откройте **Дашборды → Создать дашборд**.
2. Откройте вкладку **JSON**.
3. Вставьте содержимое `k8s/monitoring/dashboards/app-overview.json` и сохраните.

В JSON указаны `workspaceId` и `dataSourceId` текущего workspace. Для другого workspace замените их: `workspaceId` берётся со страницы workspace, а `dataSourceId` проще всего получить так: добавьте в новый дашборд любой график с источником Prometheus и скопируйте значение из вкладки JSON.

**Как сохранить изменения:** после правок в UI скопируйте JSON из этой же вкладки и перезапишите файл в репозитории.

### Удаление

`make destroy` удаляет сервисные аккаунты, ключи, секреты, кластеры и всю инфраструктуру, которая была создана через Terraform.

Вручную в Monium удаляются: workspace Prometheus, дашборд и канал уведомлений.

## Безопасность

- Состояние Terraform хранится только в Object Storage и не коммитится. Оно содержит пароль БД и ключи S3, поэтому доступ к бакету состояния должен быть ограничен.
- Файлы `secret.*` исключены из git через `.gitignore`.
- В репозитории лежит `terraform.tfvars` с идентификаторами облака и каталога. Это не учётные данные: без токена они доступа не дают.
- Файл `.terraform.lock.hcl` коммитится, чтобы версии провайдеров были воспроизводимы.
- API-ключи для метрик и логов выданы отдельным сервисным аккаунтам с минимальными правами (запись метрик и запись логов), хранятся в Lockbox и в репозиторий не попадают. Helm сохраняет значения релиза в Secret кластера, поэтому доступ к namespace `prometheus-operator-space` и `fluent-bit-monium` должен быть ограничен.
- Служебный порт приложения (9090, `/actuator`) наружу не публикуется: метрики скрейпятся через отдельный Service типа ClusterIP.
- Секретные значения приложения в репозитории не хранятся: в Git и в `values.yaml` их нет, чарт содержит только ID секрета Lockbox и имена ключей. Secret `k8s-secret` создаёт ESO, поэтому пароли не попадают ни в `--set`, ни в историю Helm-релиза `prod-app`, ни в список процессов. Secret в кластере хранится в base64 (это не шифрование), поэтому доступ к namespace `app` должен быть ограничен.
- Секреты для метрик и логов (`monitoring-secret`, `logging-secret`) передаются в чарты Prometheus и Fluent Bit командами `make prometheus-install` и `make logging-install` через `--set` (см. выше), а не через ESO.
