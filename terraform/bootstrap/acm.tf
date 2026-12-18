resource "aws_acm_certificate" "platform" {
  domain_name               = "fouadyasin.me"
  subject_alternative_names = ["*.fouadyasin.me"]
  validation_method         = "DNS"
  key_algorithm             = "RSA_2048"

  lifecycle {
    create_before_destroy = true
  }

  tags = {
    Name        = "fouads-platform-certificate"
    Project     = "fouads-platform"
    Environment = "shared"
    ManagedBy   = "terraform"
  }
}

resource "aws_route53_record" "acm_validation" {
  for_each = {
    for dvo in aws_acm_certificate.platform.domain_validation_options :
    dvo.domain_name => {
      name   = dvo.resource_record_name
      record = dvo.resource_record_value
      type   = dvo.resource_record_type
    }
    if dvo.domain_name == "fouadyasin.me"
  }

  zone_id = aws_route53_zone.platform.zone_id
  name    = each.value.name
  type    = each.value.type
  records = [each.value.record]
  ttl     = 300
}

resource "aws_acm_certificate_validation" "platform" {
  certificate_arn = aws_acm_certificate.platform.arn

  validation_record_fqdns = [
    for record in aws_route53_record.acm_validation : record.fqdn
  ]
}
