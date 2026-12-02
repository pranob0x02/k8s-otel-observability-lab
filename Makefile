LIVE_DIR := live/local-kind
KUBECONFIG := $(LIVE_DIR)/01-cluster/kubeconfig

.PHONY: plan up down status creds headlamp headlamp-token

plan:
	cd $(LIVE_DIR) && terragrunt run --all -- plan

up:
	cd $(LIVE_DIR) && terragrunt run --all --non-interactive -- apply -auto-approve
	@$(MAKE) creds

down:
	cd $(LIVE_DIR) && terragrunt run --all --non-interactive -- destroy -auto-approve

creds:
	@echo ""
	@echo "================ PLATFORM URLS & CREDENTIALS ================"
	@echo "Vault UI            : http://localhost:8200   (Token: root)"
	@echo "Grafana UI          : http://localhost:3000   (User: admin)"
	@printf "Grafana Password    : "
	@kubectl --kubeconfig=$(KUBECONFIG) -n observability get secret grafana-admin -o jsonpath='{.data.admin-password}' 2>/dev/null | base64 -d || echo "(syncing...)"
	@echo ""
	@echo "Demo App (Boutique) : http://localhost:8080"
	@echo "Alloy Live UI       : http://localhost:12345"
	@echo "Headlamp K8s UI     : http://localhost:8081  (run: make headlamp)"
	@echo "============================================================="

headlamp:
	@kubectl --kubeconfig=$(KUBECONFIG) -n kube-system port-forward svc/headlamp 8081:80

headlamp-token:
	@kubectl --kubeconfig=$(KUBECONFIG) -n kube-system create token headlamp-platform-admin

status:
	@kubectl --kubeconfig=$(KUBECONFIG) get pods -A
