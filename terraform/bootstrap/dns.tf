resource "aws_route53_zone" "platform" {
  name    = "fouadyasin.me"
  comment = "Public DNS zone for Fouad's Platform"

  lifecycle {
    prevent_destroy = true
  }

  tags = {
    Name        = "fouadyasin.me"
    Project     = "fouads-platform"
    ManagedBy   = "terraform"
    Environment = "shared"
  }
}
