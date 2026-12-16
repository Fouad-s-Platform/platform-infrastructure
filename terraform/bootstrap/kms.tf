resource "aws_kms_key" "image_signing" {
  description              = "Fouads Platform container image and attestation signing key"
  key_usage                = "SIGN_VERIFY"
  customer_master_key_spec = "ECC_NIST_P256"
  deletion_window_in_days  = 30
  is_enabled               = true

  lifecycle {
    prevent_destroy = true
  }

  tags = {
    Name    = "fouads-platform-image-signing"
    Purpose = "SupplyChainSecurity"
  }
}

resource "aws_kms_alias" "image_signing" {
  name          = "alias/fouads-platform-image-signing"
  target_key_id = aws_kms_key.image_signing.key_id
}
