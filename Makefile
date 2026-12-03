.PHONY: init format validate plan apply output destroy configmap secret k8s-deploy \
		rollout port-forward prometheus-install monitoring-deploy logging-install
TF_DIR := terraform
K8S_DIR := k8s
NAMESPACE := app
PROM_CHART := oci://cr.yandex/yc-marketplace/yandex-cloud/prometheus/charts/kube-prometheus-stack
PROM_CHART_VERSION := 88.5.2-1
PROM_NS = prometheus-operator-space
PROM_WORKSPACEID = monso1couethq5nc4ekk
FLUENT_CHART := oci://cr.yandex/yc-marketplace/yandex-cloud/fluent-bit-monium/charts/fluent-bit-collector
FLUENT_CHART_VERSION := '1.0.9+3'
FLUENT_NS := fluent-bit-monium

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

configmap:
	@cd $(TF_DIR) && \
	LOCKBOX_ID=$$(terraform output -raw lockbox_app_secret_id) && \
	SPRING_DATASOURCE_URL=$$(yc lockbox payload get --id $$LOCKBOX_ID --key SPRING_DATASOURCE_URL) && \
	SPRING_DATASOURCE_USERNAME=$$(yc lockbox payload get --id $$LOCKBOX_ID --key SPRING_DATASOURCE_USERNAME) && \
	STORAGE_S3_BUCKET=$$(terraform output -raw s3_bucket) && \
	export SPRING_DATASOURCE_URL SPRING_DATASOURCE_USERNAME STORAGE_S3_BUCKET && \
	envsubst '$$SPRING_DATASOURCE_URL $$SPRING_DATASOURCE_USERNAME $$STORAGE_S3_BUCKET' < ../$(K8S_DIR)/app-configmap.yml.tpl | kubectl apply -f -

secret:
	@cd $(TF_DIR) && \
	LOCKBOX_ID=$$(terraform output -raw lockbox_app_secret_id) && \
	SPRING_DATASOURCE_PASSWORD=$$(yc lockbox payload get --id $$LOCKBOX_ID --key SPRING_DATASOURCE_PASSWORD) && \
	STORAGE_S3_ACCESSKEY=$$(yc lockbox payload get --id $$LOCKBOX_ID --key STORAGE_S3_ACCESSKEY) && \
	STORAGE_S3_SECRETKEY=$$(yc lockbox payload get --id $$LOCKBOX_ID --key STORAGE_S3_SECRETKEY) && \
	export SPRING_DATASOURCE_PASSWORD STORAGE_S3_ACCESSKEY STORAGE_S3_SECRETKEY && \
	envsubst '$$SPRING_DATASOURCE_PASSWORD $$STORAGE_S3_ACCESSKEY $$STORAGE_S3_SECRETKEY' < ../$(K8S_DIR)/app-secret.yml.tpl | kubectl apply -f -

k8s-deploy:
	@cd $(K8S_DIR) && kubectl apply -f app-namespace.yml
	@$(MAKE) configmap
	@$(MAKE) secret
	@cd $(K8S_DIR) && kubectl apply -f app-deployment.yml && \
	kubectl apply -f app-service.yml && \
	kubectl apply -f app-pdb.yml && \
	kubectl apply -f app-hpa.yml && \
	kubectl rollout status deployment/app-deployment -n $(NAMESPACE) --timeout=5m

rollout:
	kubectl rollout restart deployment/app-deployment -n $(NAMESPACE)

port-forward:
	kubectl port-forward deployment/app-deployment 8080:8080 -n $(NAMESPACE)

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

monitoring-deploy:
	@cd $(K8S_DIR) && \
	kubectl apply -f app-metrics-service.yml -f app-servicemonitor.yml -f app-alerts.yml 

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
