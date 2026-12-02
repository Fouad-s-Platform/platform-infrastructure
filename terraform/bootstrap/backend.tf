terraform {
  backend "s3" {
    bucket       = "fouads-platform-terraform-state-793892628442"
    key          = "bootstrap/terraform.tfstate"
    region       = "eu-north-1"
    encrypt      = true
    use_lockfile = true
  }
}
