.PHONY: init format validate plan apply output destroy prometheus-install \
		logging-install lint template helm-deploy uninstall eso-install

# Переменные директорий
TF_DIR := terraform
K8S_DIR := k8s
HELM_DIR := k8s/bulletin-board

# Переменные Helm-чарта kube-prometheus-stack
PROM_CHART := oci://cr.yandex/yc-marketplace/yandex-cloud/prometheus/charts/kube-prometheus-stack
PROM_CHART_VERSION := 88.5.2-1
PROM_NS = prometheus-operator-space
PROM_WORKSPACEID = monso1couethq5nc4ekk

# Переменные Helm-чарта luent-bit-collector
FLUENT_CHART := oci://cr.yandex/yc-marketplace/yandex-cloud/fluent-bit-monium/charts/fluent-bit-collector
FLUENT_CHART_VERSION := '1.0.9+3'
FLUENT_NS := fluent-bit-monium

# Переменные Helm-чарта приложения
APP_NS := app
APP_RELEASE_NAME := prod-app

# Переменные Helm-чарта External Secrets Operator
ESO_CHART := oci://cr.yandex/yc-marketplace/yandex-cloud/external-secrets/charts/external-secrets
ESO_CHART_VERSION := 2.5.0-2
ESO_NS := eso

init:
	@cd $(TF_DIR) && terraform init -backend-config=secret.backend.tfvars

format:
	@cd $(TF_DIR) && terraform fmt

validate:
	@cd $(TF_DIR) && terraform validate

plan:
	@cd $(TF_DIR) && terraform plan

apply:
	@cd $(TF_DIR) && terraform apply

output:
	@cd $(TF_DIR) && terraform output

destroy:
	@cd $(TF_DIR) && terraform destroy


prometheus-install:
	@cd $(TF_DIR) && \
	LOCKBOX_ID=$$(terraform output -raw lockbox_monitoring_secret_id) && \
	MONITORING_API_KEY=$$(yc lockbox payload get --id $$LOCKBOX_ID --key MONITORING_API_KEY) && \
	helm upgrade --install prometheus $(PROM_CHART) --version $(PROM_CHART_VERSION) \
  	  --namespace $(PROM_NS) \
  	  --create-namespace \
  	  --set prometheusWorkspaceId=$(PROM_WORKSPACEID) \
  	  --set iam_api_key_value_generated.secretAccessKey="$$MONITORING_API_KEY" \
	  -f ../$(K8S_DIR)/monitoring/prometheus-values.yml \
	  --wait --timeout 10m

logging-install:
	@cd $(TF_DIR) && \
	LOCKBOX_ID=$$(terraform output -raw lockbox_logging_secret_id) && \
	LOGGING_API_KEY=$$(yc lockbox payload get --id $$LOCKBOX_ID --key LOGGING_API_KEY) && \
	helm upgrade --install fluentbit $(FLUENT_CHART) --version $(FLUENT_CHART_VERSION) \
  	  --namespace $(FLUENT_NS) \
  	  --create-namespace \
	  --set monium.projectId=folder__b1gclhrkrafjp6jmgnps \
	  --set monium.cluster=default \
	  --set 'monium.namespaces={$(APP_NS)}' \
	  --set monium.auth.apiKey="$$LOGGING_API_KEY"

lint:
	@cd $(HELM_DIR) && helm lint .

template:
	@cd $(HELM_DIR) && helm template .	

eso-install:
	@cd $(TF_DIR) && \
    helm upgrade --install external-secrets $(ESO_CHART) --version $(ESO_CHART_VERSION) \
      --namespace $(ESO_NS) \
      --create-namespace \
      --set-file auth.json=./secret.eso-sa-key.json \
	  --wait \
	  --timeout 5m && \
	cd ../$(K8S_DIR)/eso && \
	kubectl --namespace $(ESO_NS) apply -f secret-store.yaml

helm-deploy:
	@cd $(TF_DIR) && \
	LOCKBOX_ID=$$(terraform output -raw lockbox_app_secret_id) && \
	STORAGE_S3_BUCKET=$$(terraform output -raw s3_bucket) && \
	cd ../$(HELM_DIR)/ && \
	helm upgrade --install $(APP_RELEASE_NAME) . \
  	  --namespace $(APP_NS) \
  	  --create-namespace \
	  --set configMap.storage_s3_bucket="$$STORAGE_S3_BUCKET" \
	  --set-string externalSecret.remoteRefKey="$$LOCKBOX_ID" \
	  --wait --timeout 5m

uninstall:
	@cd $(HELM_DIR) && helm uninstall $(APP_RELEASE_NAME) -n $(APP_NS)