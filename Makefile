.PHONY: init format validate plan apply output destroy prometheus-install \
		logging-install lint template helm-deploy uninstall

TF_DIR := terraform
K8S_DIR := k8s
HELM_DIR := k8s/bulletin-board
NAMESPACE := app
PROM_CHART := oci://cr.yandex/yc-marketplace/yandex-cloud/prometheus/charts/kube-prometheus-stack
PROM_CHART_VERSION := 88.5.2-1
PROM_NS = prometheus-operator-space
PROM_WORKSPACEID = monso1couethq5nc4ekk
FLUENT_CHART := oci://cr.yandex/yc-marketplace/yandex-cloud/fluent-bit-monium/charts/fluent-bit-collector
FLUENT_CHART_VERSION := '1.0.9+3'
FLUENT_NS := fluent-bit-monium
APP_NS := app
APP_RELEASE_NAME := prod-app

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
	  --set 'monium.namespaces={app}' \
	  --set monium.auth.apiKey="$$LOGGING_API_KEY"

lint:
	@cd $(HELM_DIR) && helm lint .

template:
	@cd $(HELM_DIR) && helm template .	

helm-deploy:
	cd $(TF_DIR) && \
	LOCKBOX_ID=$$(terraform output -raw lockbox_app_secret_id) && \
	SPRING_DATASOURCE_URL=$$(yc lockbox payload get --id $$LOCKBOX_ID --key SPRING_DATASOURCE_URL) && \
	SPRING_DATASOURCE_USERNAME=$$(yc lockbox payload get --id $$LOCKBOX_ID --key SPRING_DATASOURCE_USERNAME) && \
	STORAGE_S3_BUCKET=$$(terraform output -raw s3_bucket) && \
	SPRING_DATASOURCE_PASSWORD=$$(yc lockbox payload get --id $$LOCKBOX_ID --key SPRING_DATASOURCE_PASSWORD) && \
	STORAGE_S3_ACCESSKEY=$$(yc lockbox payload get --id $$LOCKBOX_ID --key STORAGE_S3_ACCESSKEY) && \
	STORAGE_S3_SECRETKEY=$$(yc lockbox payload get --id $$LOCKBOX_ID --key STORAGE_S3_SECRETKEY) && \
	cd ../$(HELM_DIR)/ && \
	helm upgrade --install $(APP_RELEASE_NAME) . \
  	  --namespace $(APP_NS) \
  	  --create-namespace \
	  --set-string configMap.spring_datasource_url="$$SPRING_DATASOURCE_URL" \
	  --set configMap.spring_datasource_username="$$SPRING_DATASOURCE_USERNAME" \
	  --set configMap.storage_s3_bucket="$$STORAGE_S3_BUCKET" \
	  --set lockboxSecret.spring_datasource_password="$$SPRING_DATASOURCE_PASSWORD" \
	  --set lockboxSecret.storage_s3_accesskey="$$STORAGE_S3_ACCESSKEY" \
	  --set lockboxSecret.storage_s3_secretkey="$$STORAGE_S3_SECRETKEY"
	  --wait --timeout 5m

uninstall:
	@cd $(HELM_DIR) && helm uninstall $(APP_RELEASE_NAME) -n $(APP_NS)