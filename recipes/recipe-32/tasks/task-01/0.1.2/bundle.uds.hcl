uds {
  bundle_api_version = "uds.dev/v1alpha1"
}

metadata {
  name    = "trial-task-01"
  version = "0.1.2"
}

package "trial-task-01" {
  source = "./zarf-package-trial-task-01-amd64-0.1.2.tar.zst"
  signature_verification {
    verify = false
  }
}
