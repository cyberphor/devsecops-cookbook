uds {
  bundle_api_version = "uds.dev/v1alpha1"
}

metadata {
  name    = "deployment-engineer"
  version = "1.0.1"
}

package "deployment-engineer" {
  source       = "./zarf-package-deployment-engineer-amd64-1.0.1.tar.zst"
  values_files = ["values.yaml"]
  signature_verification {
    verify = false
  }
}
