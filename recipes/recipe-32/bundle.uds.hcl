uds {
  bundle_api_version = "uds.dev/v1alpha1"
}

metadata {
  name    = "harbor-benchmark"
  version = "0.1.3"
}

package "harbor-benchmark" {
  source = "./zarf-package-harbor-benchmark-amd64-0.1.3.tar.zst"
  values_files = ["harbor/values.yaml"]
  signature_verification {
    verify = false
  }
}
