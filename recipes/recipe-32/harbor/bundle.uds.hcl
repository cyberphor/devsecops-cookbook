uds {
  bundle_api_version = "uds.dev/v1alpha1"
}

metadata {
  name    = "harbor"
  version = "0.31.0"
}

package "harbor" {
  source = "./zarf-package-harbor-amd64-0.31.0.tar.zst"
  signature_verification {
    verify = false
  }
}
