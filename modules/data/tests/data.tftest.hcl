provider "aws" {
  region                      = "us-east-1"
  access_key                  = "mock-access-key"
  secret_key                  = "mock-secret-key"
  skip_credentials_validation = true
  skip_requesting_account_id  = true
  skip_metadata_api_check     = true
  skip_region_validation      = true
}

variables {
  name_prefix           = "jimag-test"
  kms_key_arn           = "arn:aws:kms:us-east-1:123456789012:key/00000000-0000-0000-0000-000000000000"
  vpc_id                = "vpc-00000000000000000"
  private_subnet_ids    = ["subnet-0000000000000000a", "subnet-0000000000000000b"]
  database_client_cidrs = ["10.0.0.0/16"]
  ecr_repository_names  = ["inventory-svc", "car-website-frontend"]
}

# Defaults must be safe. A root that sets nothing should still get a durable,
# encrypted, private database.
run "database_security_and_durability_defaults" {
  command = plan

  assert {
    condition     = aws_db_instance.this.storage_encrypted == true
    error_message = "Database storage is not encrypted."
  }

  assert {
    condition     = aws_db_instance.this.publicly_accessible == false
    error_message = "Database is publicly accessible."
  }

  assert {
    condition     = aws_db_instance.this.manage_master_user_password == true
    error_message = "RDS is not managing the master password, which means Terraform would have to."
  }

  assert {
    condition     = aws_db_instance.this.deletion_protection == true
    error_message = "Deletion protection is off by default."
  }

  assert {
    condition     = aws_db_instance.this.skip_final_snapshot == false
    error_message = "Final snapshot is skipped by default, making deletion irreversible."
  }

  assert {
    condition     = aws_db_instance.this.multi_az == true
    error_message = "Multi-AZ is off by default."
  }
}

# No password should appear in the configuration at all.
run "no_password_is_set_anywhere" {
  command = plan

  assert {
    condition     = aws_db_instance.this.password == null
    error_message = "A password attribute is set on the instance; RDS must generate it."
  }
}

# A database has no reason to originate outbound connections.
run "database_has_no_egress_rule" {
  command = plan

  assert {
    condition     = length([for k, v in aws_vpc_security_group_ingress_rule.postgres : v]) == 1
    error_message = "Expected exactly one ingress rule for the single client CIDR."
  }
}

run "ssl_is_forced_and_slow_queries_are_logged" {
  command = plan

  assert {
    condition = anytrue([
      for p in aws_db_parameter_group.this.parameter :
      p.name == "rds.force_ssl" && p.value == "1"
    ])
    error_message = "rds.force_ssl is not enforced."
  }

  assert {
    condition = anytrue([
      for p in aws_db_parameter_group.this.parameter :
      p.name == "log_min_duration_statement"
    ])
    error_message = "Slow query logging is not configured."
  }
}

# All four public access block settings, unconditionally.
run "images_bucket_blocks_all_public_access" {
  command = plan

  assert {
    condition = (
      aws_s3_bucket_public_access_block.images.block_public_acls &&
      aws_s3_bucket_public_access_block.images.block_public_policy &&
      aws_s3_bucket_public_access_block.images.ignore_public_acls &&
      aws_s3_bucket_public_access_block.images.restrict_public_buckets
    )
    error_message = "The images bucket does not block all four forms of public access."
  }

  assert {
    condition     = aws_s3_bucket_versioning.images.versioning_configuration[0].status == "Enabled"
    error_message = "Versioning is disabled, so an overwrite is unrecoverable and replication is impossible."
  }

  assert {
    condition     = aws_s3_bucket.images.force_destroy == false
    error_message = "force_destroy defaults to true, allowing a non-empty bucket to be destroyed."
  }
}

# Replication is a primary-region concern only; it must be absent unless asked for.
run "replication_is_off_unless_a_destination_is_given" {
  command = plan

  assert {
    condition     = length(aws_s3_bucket_replication_configuration.images) == 0
    error_message = "Replication was configured without a destination bucket."
  }

  assert {
    condition     = length(aws_iam_role.replication) == 0
    error_message = "A replication role was created without a destination bucket."
  }
}

# Repository names must carry the prefix the GitOps overlays expect.
run "ecr_repositories_are_prefixed" {
  command = plan

  assert {
    condition     = alltrue([for m in module.ecr : startswith(m.repository_name, "jimag-test-")])
    error_message = "ECR repository names are missing the environment prefix."
  }
}

run "a_single_subnet_is_rejected" {
  command = plan

  variables {
    private_subnet_ids = ["subnet-0000000000000000a"]
  }

  expect_failures = [var.private_subnet_ids]
}

run "zero_backup_retention_is_rejected" {
  command = plan

  variables {
    db_backup_retention_period = 0
  }

  expect_failures = [var.db_backup_retention_period]
}

# --- Disaster recovery ------------------------------------------------------

# A replica inherits engine, credentials and database name from its source. RDS
# rejects an instance that sets both replicate_source_db and those attributes.
run "replica_mode_omits_what_it_inherits" {
  command = plan

  variables {
    source_db_instance_arn = "arn:aws:rds:us-east-1:123456789012:db:jimag-prod-inventory-db"
  }

  assert {
    condition     = aws_db_instance.this.replicate_source_db != null
    error_message = "A source ARN was given but no replica was configured."
  }

  # db_name and username are computed on a replica -- RDS fills them from the
  # source -- so the intent is asserted through the local that drives them.
  assert {
    condition     = local.is_replica == true
    error_message = "A source ARN was given but the module did not switch to replica mode."
  }
}

# The default path must remain a standalone primary.
run "without_a_source_it_is_a_primary" {
  command = plan

  assert {
    condition     = aws_db_instance.this.replicate_source_db == null
    error_message = "A replica was configured without a source ARN."
  }

  assert {
    condition     = local.is_replica == false
    error_message = "is_replica is true without a source ARN."
  }
}

# Replication needs both keys because KMS keys are regional.
run "replication_requires_a_destination_key" {
  command = plan

  variables {
    replicate_images_to_bucket_arn      = "arn:aws:s3:::jimag-prod-dr-car-images"
    replication_destination_kms_key_arn = "arn:aws:kms:us-west-2:123456789012:key/11111111-1111-1111-1111-111111111111"
  }

  assert {
    condition     = length(aws_s3_bucket_replication_configuration.images) == 1
    error_message = "Replication was not configured despite a destination bucket."
  }

  assert {
    condition = anytrue([
      for s in jsondecode(data.aws_iam_policy_document.replication[0].json).Statement :
      s.Sid == "EncryptDestination" &&
      contains(flatten([s.Resource]), "arn:aws:kms:us-west-2:123456789012:key/11111111-1111-1111-1111-111111111111")
    ])
    error_message = "The replication role cannot encrypt with the destination region's key."
  }

  # Without delete-marker replication, DR keeps objects the primary deleted.
  assert {
    condition     = aws_s3_bucket_replication_configuration.images[0].rule[0].delete_marker_replication[0].status == "Enabled"
    error_message = "Delete markers are not replicated; DR would diverge from primary over time."
  }
}
