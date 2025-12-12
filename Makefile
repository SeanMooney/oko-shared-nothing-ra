# VERSION defines the project version for the bundle.
# Update this value when you upgrade the version of your project.
# To re-generate a bundle for another specific version without changing the standard setup, you can:
# - use the VERSION as arg of the bundle target (e.g make bundle VERSION=0.0.2)
# - use environment variables to overwrite this value (e.g export VERSION=0.0.2)
VERSION ?= 0.0.1

# CHANNELS define the bundle channels used in the bundle.
# Add a new line here if you would like to change its default config. (E.g CHANNELS = "candidate,fast,stable")
# To re-generate a bundle for other specific channels without changing the standard setup, you can:
# - use the CHANNELS as arg of the bundle target (e.g make bundle CHANNELS=candidate,fast,stable)
# - use environment variables to overwrite this value (e.g export CHANNELS="candidate,fast,stable")
ifneq ($(origin CHANNELS), undefined)
BUNDLE_CHANNELS := --channels=$(CHANNELS)
endif

# DEFAULT_CHANNEL defines the default channel used in the bundle.
# Add a new line here if you would like to change its default config. (E.g DEFAULT_CHANNEL = "stable")
# To re-generate a bundle for any other default channel without changing the default setup, you can:
# - use the DEFAULT_CHANNEL as arg of the bundle target (e.g make bundle DEFAULT_CHANNEL=stable)
# - use environment variables to overwrite this value (e.g export DEFAULT_CHANNEL="stable")
ifneq ($(origin DEFAULT_CHANNEL), undefined)
BUNDLE_DEFAULT_CHANNEL := --default-channel=$(DEFAULT_CHANNEL)
endif
BUNDLE_METADATA_OPTS ?= $(BUNDLE_CHANNELS) $(BUNDLE_DEFAULT_CHANNEL)

# IMAGE_TAG_BASE defines the docker.io namespace and part of the image name for remote images.
# This variable is used to construct full image tags for bundle and catalog images.
#
# For example, running 'make bundle-build bundle-push catalog-build catalog-push' will build and push both
# openstack.org/watcher-operator-bundle:$VERSION and openstack.org/watcher-operator-catalog:$VERSION.
IMAGE_TAG_BASE ?= quay.io/$(USER)/watcher-operator

# BUNDLE_IMG defines the image:tag used for the bundle.
# You can use it as an arg. (E.g make bundle-build BUNDLE_IMG=<some-registry>/<project-name-bundle>:<tag>)
BUNDLE_IMG ?= $(IMAGE_TAG_BASE)-bundle:v$(VERSION)

# BUNDLE_GEN_FLAGS are the flags passed to the operator-sdk generate bundle command
BUNDLE_GEN_FLAGS ?= -q --overwrite --version $(VERSION) $(BUNDLE_METADATA_OPTS)

# USE_IMAGE_DIGESTS defines if images are resolved via tags or digests
# You can enable this value if you would like to use SHA Based Digests
# To enable set flag to true
USE_IMAGE_DIGESTS ?= false
ifeq ($(USE_IMAGE_DIGESTS), true)
	BUNDLE_GEN_FLAGS += --use-image-digests
endif

# Set the Operator SDK version to use. By default, what is installed on the system is used.
# This is useful for CI or a project to utilize a specific version of the operator-sdk toolkit.
OPERATOR_SDK_VERSION ?= v1.41.1

# Image URL to use all building/pushing image targets
DEFAULT_IMG ?= quay.io/openstack-k8s-operators/watcher-operator:latest
IMG ?= $(DEFAULT_IMG)
# ENVTEST_K8S_VERSION refers to the version of kubebuilder assets to be downloaded by envtest binary.
ENVTEST_K8S_VERSION = 1.31

# Get the currently used golang install path (in GOPATH/bin, unless GOBIN is set)
ifeq (,$(shell go env GOBIN))
GOBIN=$(shell go env GOPATH)/bin
else
GOBIN=$(shell go env GOBIN)
endif

# Setting SHELL to bash allows bash commands to be executed by recipes.
# Options are set to exit when a recipe line exits non-zero or a piped command fails.
SHELL = /usr/bin/env bash -o pipefail
.SHELLFLAGS = -ec

GOTOOLCHAIN_VERSION ?= go1.24.0

.PHONY: all
all: build

##@ General

# The help target prints out all targets with their descriptions organized
# beneath their categories. The categories are represented by '##@' and the
# target descriptions by '##'. The awk commands is responsible for reading the
# entire set of makefiles included in this invocation, looking for lines of the
# file as xyz: ## something, and then pretty-format the target and help. Then,
# if there's a line with ##@ something, that gets pretty-printed as a category.
# More info on the usage of ANSI control characters for terminal formatting:
# https://en.wikipedia.org/wiki/ANSI_escape_code#SGR_parameters
# More info on the awk command:
# http://linuxcommand.org/lc3_adv_awk.php

.PHONY: help
help: ## Display this help.
	@awk 'BEGIN {FS = ":.*##"; printf "\nUsage:\n  make \033[36m<target>\033[0m\n"} /^[a-zA-Z_0-9-]+:.*?##/ { printf "  \033[36m%-15s\033[0m %s\n", $$1, $$2 } /^##@/ { printf "\n\033[1m%s\033[0m\n", substr($$0, 5) } ' $(MAKEFILE_LIST)
##@ Build


##@ Build Dependencies

## Location to install dependencies to
LOCALBIN ?= $(shell pwd)/bin
$(LOCALBIN):
	mkdir -p $(LOCALBIN)

## Tool Binaries
KUSTOMIZE ?= $(LOCALBIN)/kustomize
CONTROLLER_GEN ?= $(LOCALBIN)/controller-gen
ENVTEST ?= $(LOCALBIN)/setup-envtest
GINKGO ?= $(LOCALBIN)/ginkgo

## Tool Versions
KUSTOMIZE_VERSION ?= v5.6.0
CONTROLLER_TOOLS_VERSION ?= v0.18.0
SETUP_ENVTEST_VERSION ?= release-0.22

KUSTOMIZE_INSTALL_SCRIPT ?= "https://raw.githubusercontent.com/kubernetes-sigs/kustomize/master/hack/install_kustomize.sh"
.PHONY: kustomize
kustomize: $(KUSTOMIZE) ## Download kustomize locally if necessary. If wrong version is installed, it will be removed before downloading.
$(KUSTOMIZE): $(LOCALBIN)
	@if test -x $(LOCALBIN)/kustomize && ! $(LOCALBIN)/kustomize version | grep -q $(KUSTOMIZE_VERSION); then \
		echo "$(LOCALBIN)/kustomize version is not expected $(KUSTOMIZE_VERSION). Removing it before installing."; \
		rm -rf $(LOCALBIN)/kustomize; \
	fi
	test -s $(LOCALBIN)/kustomize || { curl -Ss $(KUSTOMIZE_INSTALL_SCRIPT) | bash -s -- $(subst v,,$(KUSTOMIZE_VERSION)) $(LOCALBIN); }

.PHONY: controller-gen
controller-gen: $(CONTROLLER_GEN) ## Download controller-gen locally if necessary. If wrong version is installed, it will be overwritten.
$(CONTROLLER_GEN): $(LOCALBIN)
	test -s $(LOCALBIN)/controller-gen && $(LOCALBIN)/controller-gen --version | grep -q $(CONTROLLER_TOOLS_VERSION) || \
	GOBIN=$(LOCALBIN) go install sigs.k8s.io/controller-tools/cmd/controller-gen@$(CONTROLLER_TOOLS_VERSION)

.PHONY: envtest
envtest: $(ENVTEST) ## Download envtest-setup locally if necessary.
$(ENVTEST): $(LOCALBIN)
	test -s $(LOCALBIN)/setup-envtest || GOBIN=$(LOCALBIN) go install sigs.k8s.io/controller-runtime/tools/setup-envtest@$(SETUP_ENVTEST_VERSION)


.PHONY: ginkgo
ginkgo: $(GINKGO) ## Download ginkgo locally if necessary.
$(GINKGO): $(LOCALBIN)
	test -s $(LOCALBIN)/ginkgo || GOBIN=$(LOCALBIN) go install github.com/onsi/ginkgo/v2/ginkgo


.PHONY: operator-sdk
OPERATOR_SDK ?= $(LOCALBIN)/operator-sdk
operator-sdk: ## Download operator-sdk locally if necessary.
ifeq (,$(wildcard $(OPERATOR_SDK)))
ifeq (, $(shell which operator-sdk 2>/dev/null))
	@{ \
	set -e ;\
	mkdir -p $(dir $(OPERATOR_SDK)) ;\
	OS=$(shell go env GOOS) && ARCH=$(shell go env GOARCH) && \
	curl -sSLo $(OPERATOR_SDK) https://github.com/operator-framework/operator-sdk/releases/download/$(OPERATOR_SDK_VERSION)/operator-sdk_$${OS}_$${ARCH} ;\
	chmod +x $(OPERATOR_SDK) ;\
	}
else
OPERATOR_SDK = $(shell which operator-sdk)
endif
endif

##@ Kuttl Testing - Shared-Nothing Reference Architecture

KUTTL_SUITE ?= default
KUTTL_NAMESPACE ?= shared-nothing-ra-$(KUTTL_SUITE)
KUTTL_SUITE_DIR ?= kuttl/test-suites/$(KUTTL_SUITE)

# Timeout settings
CONTROLPLANE_TIMEOUT ?= 300s
DATAPLANE_TIMEOUT ?= 600s

.PHONY: kuttl-controlplane-deploy
kuttl-controlplane-deploy: ## Deploy the control plane only
	oc apply -k $(KUTTL_SUITE_DIR)/controlplane/ --timeout=120s
	oc wait -n $(KUTTL_NAMESPACE) openstackcontrolplane openstack --for condition=Ready --timeout=$(CONTROLPLANE_TIMEOUT)

.PHONY: kuttl-dataplane-deploy
kuttl-dataplane-deploy: ## Deploy the data plane only (requires control plane to be ready)
	oc apply -k $(KUTTL_SUITE_DIR)/dataplane/ --timeout=120s
	oc wait -n $(KUTTL_NAMESPACE) openstackdataplanedeployment edpm-deployment --for condition=Ready --timeout=$(DATAPLANE_TIMEOUT)
	# Map compute nodes to Nova cells - required for tempest/instance scheduling
	oc rsh -n $(KUTTL_NAMESPACE) nova-cell0-conductor-0 nova-manage cell_v2 discover_hosts --verbose

.PHONY: kuttl-test-prep
kuttl-test-prep: kuttl-controlplane-deploy kuttl-dataplane-deploy ## Deploy both control plane and data plane

.PHONY: kuttl-controlplane-test
kuttl-controlplane-test: ## Run control plane kuttl tests only
	oc kuttl test --v 1 --start-kind=false --config $(KUTTL_SUITE_DIR)/config.yaml --test controlplane_tests

.PHONY: kuttl-dataplane-test
kuttl-dataplane-test: ## Run data plane kuttl tests only
	oc kuttl test --v 1 --start-kind=false --config $(KUTTL_SUITE_DIR)/config.yaml --test dataplane_tests

.PHONY: kuttl-tempest-test
kuttl-tempest-test: ## Run tempest kuttl tests only
	oc kuttl test --v 1 --start-kind=false --config $(KUTTL_SUITE_DIR)/config.yaml --test tempest_tests

.PHONY: kuttl-test-run
kuttl-test-run: ## Run all kuttl tests
	oc kuttl test --v 1 --start-kind=false --config $(KUTTL_SUITE_DIR)/config.yaml

.PHONY: kuttl-test
kuttl-test: kuttl-test-prep kuttl-test-run ## Deploy and run all tests

.PHONY: kuttl-test-cleanup
kuttl-test-cleanup: ## Clean up kuttl test resources
	# only cleanup if the $(KUTTL_NAMESPACE) exists
	$(eval namespace_exists=$(shell oc get namespace $(KUTTL_NAMESPACE) --ignore-not-found -o name))
	# We need to order the deletion. Simply deleting the namespace will
	# result in errors in mariadb- and keystone-operator and then
	# finalizer removal get stuck blocking the namespace deletion.
	if [ "${namespace_exists}" != "" ]; then \
		oc delete --wait=true --all=true -n $(KUTTL_NAMESPACE) --timeout=120s OpenStackDataPlaneDeployment || true; \
		oc delete --wait=true --all=true -n $(KUTTL_NAMESPACE) --timeout=120s OpenStackDataPlaneNodeSet || true; \
		oc delete --wait=true --all=true -n $(KUTTL_NAMESPACE) --timeout=120s Watcher || true; \
		oc delete --wait=true --all=true -n $(KUTTL_NAMESPACE) --timeout=120s OpenStackControlPlane; \
		oc delete --wait=true namespace $(KUTTL_NAMESPACE); \
		oc get pv |grep "Released.*crc-csi-hostpath-provisioner"|awk '{print $$1}'|xargs -I {} oc delete pv {} ;\
	else \
		echo "Namespace already cleaned up. Nothing to do"; \
	fi

##@ Examples Generation

EXAMPLES_DIR ?= examples

.PHONY: generate-examples
generate-examples: kustomize generate-controlplane-example generate-dataplane-example ## Generate all example manifests

.PHONY: generate-controlplane-example
generate-controlplane-example: kustomize ## Generate control plane example manifest
	mkdir -p $(EXAMPLES_DIR)
	$(KUSTOMIZE) build $(KUTTL_SUITE_DIR)/controlplane > $(EXAMPLES_DIR)/controlplane.yaml

.PHONY: generate-dataplane-example
generate-dataplane-example: kustomize ## Generate dataplane example manifest
	mkdir -p $(EXAMPLES_DIR)
	$(KUSTOMIZE) build $(KUTTL_SUITE_DIR)/dataplane > $(EXAMPLES_DIR)/dataplane.yaml