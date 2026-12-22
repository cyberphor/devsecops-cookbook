uds {
  bundle_api_version = "uds.dev/v1alpha1"
}

metadata {
  name    = "harbor-benchmark"
  version = "1.0.0"
}

package "harbor-benchmark" {
  source = "./zarf-package-harbor-benchmark-amd64-1.0.0.tar.zst"
  signature_verification {
    verify = false
  }
}
