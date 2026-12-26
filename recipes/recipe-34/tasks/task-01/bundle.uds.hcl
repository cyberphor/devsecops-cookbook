uds {
  bundle_api_version = "uds.dev/v1alpha1"
}

metadata {
  name    = "trial-task-01"
  version = "@VERSION@"
}

package "trial-task-01" {
  source = "./zarf-package-trial-task-01-amd64-@VERSION@.tar.zst"
  signature_verification {
    verify = false
  }
}
