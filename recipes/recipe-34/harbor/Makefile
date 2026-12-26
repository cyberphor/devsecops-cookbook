# ---------------------------------------------------------
# Set default values
# ---------------------------------------------------------

export CLI_FEATURES := NextMode=true

# ---------------------------------------------------------
# Build the Harbor container image
# ---------------------------------------------------------

.PHONY: build-harbor-container-image
.SILENT: build-harbor-container-image

build-harbor-container-image:
	docker build -f harbor/Dockerfile -t harbor:0.31.0 harbor/

# ---------------------------------------------------------
# Build the Harbor Zarf package
# ---------------------------------------------------------

.PHONY: build-harbor-zarf-package
.SILENT: build-harbor-zarf-package

build-harbor-zarf-package: build-harbor-container-image
	uds tools zarf package create harbor/ --output harbor/

# ---------------------------------------------------------
# Build the Harbor UDS bundle
# ---------------------------------------------------------

.PHONY: build-harbor-uds-bundle
.SILENT: build-harbor-uds-bundle

build-harbor-uds-bundle: build-harbor-zarf-package
	uds bundle create harbor/ --unsigned

# ---------------------------------------------------------
# Deploy the Harbor UDS bundle
# ---------------------------------------------------------

.PHONY: build-harbor-uds-bundle
.SILENT: build-harbor-uds-bundle

deploy-harbor: build-harbor-uds-bundle
	uds bundle deploy harbor/uds-bundle-harbor-amd64-0.31.0.tar.zst --skip-signature-verification 

# ---------------------------------------------------------
# Remove Harbor
# ---------------------------------------------------------

.PHONY: remove-harbor
.SILENT: remove-harbor

remove-harbor:
	uds bundle remove harbor/uds-bundle-harbor-amd64-0.31.0.tar.zst --skip-signature-verification
	kubectl delete ns harbor --ignore-not-found=true
