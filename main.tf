terraform {
  required_version = ">= 1.5.0"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
    tls = {
      source  = "hashicorp/tls"
      version = "~> 4.0"
    }
    google = {
      source  = "hashicorp/google"
      version = "~> 5.0"
    }
    googleworkspace = {
      source  = "hashicorp/googleworkspace"
      version = "~> 0.7"
    }
  }
}

provider "aws" {
  region  = var.aws_region
  profile = var.aws_profile
}

provider "googleworkspace" {
  credentials             = var.google_workspace_credentials_file != "" ? file(var.google_workspace_credentials_file) : null
  impersonated_user_email = var.google_workspace_admin_email != "" ? var.google_workspace_admin_email : null
  customer_id             = var.google_workspace_customer_id

  oauth_scopes = [
    "https://www.googleapis.com/auth/admin.directory.group",
    "https://www.googleapis.com/auth/admin.directory.group.member",
    "https://www.googleapis.com/auth/admin.directory.group.readonly",
    "https://www.googleapis.com/auth/admin.directory.group.member.readonly",
    "https://www.googleapis.com/auth/admin.directory.user.readonly",
    "https://www.googleapis.com/auth/admin.directory.userschema.readonly"
  ]
}

variable "aws_region" {
  description = "Deployment region"
  type        = string
  default     = "ap-southeast-2"
}

variable "aws_profile" {
  description = "Named AWS CLI profile to use for credentials"
  type        = string
  default     = "ce-prod"
}

variable "instance_type" {
  description = "EC2 instance type for the NICE DCV host"
  type        = string
  default     = "t3.large"
}

variable "dcv_enabled" {
  description = "Set to false to skip provisioning the NICE DCV host."
  type        = bool
  default     = true
}

variable "ubuntu_password" {
  description = "Initial password for the ubuntu user (reset immediately after first login)"
  type        = string
  sensitive   = true
  default     = null
  validation {
    condition     = var.dcv_enabled == false || (var.ubuntu_password != null && trim(var.ubuntu_password) != "")
    error_message = "ubuntu_password must be provided whenever dcv_enabled is true."
  }
}

variable "ssosync_enabled" {
  description = "Set to true to deploy the ssosync Lambda that keeps IAM Identity Center groups in sync."
  type        = bool
  default     = true
}

variable "ssosync_secret_arns" {
  description = "Pre-created Secrets Manager ARNs for Google credentials, admin email, SCIM endpoint URL, SCIM access token, Identity Center region, and Identity Store ID (in that order)."
  type = object({
    google_credentials = string
    google_admin_email = string
    scim_endpoint      = string
    scim_token         = string
    region             = string
    identity_store_id  = string
  })
  default  = null
  nullable = true
}

variable "ssosync_secret_names" {
  description = "Secrets Manager names to look up automatically when ssosync_secret_arns is null."
  type = object({
    google_credentials = string
    google_admin_email = string
    scim_endpoint      = string
    scim_token         = string
    region             = string
    identity_store_id  = string
  })
  default = {
    google_credentials = "SSOSyncGoogleCredentials"
    google_admin_email = "SSOSyncGoogleAdminEmail"
    scim_endpoint      = "SSOSyncSCIMEndpointUrl"
    scim_token         = "SSOSyncSCIMAccessToken"
    region             = "SSOSyncRegion"
    identity_store_id  = "SSOSyncIdentityStoreID"
  }
}

variable "ssosync_stack_name" {
  description = "Name to give the Serverless Application Repository stack that hosts ssosync."
  type        = string
  default     = "ssosync-app"
}

variable "ssosync_function_name" {
  description = "Optional explicit Lambda function name for ssosync. Leave empty to use the default."
  type        = string
  default     = ""
}

variable "ssosync_schedule_expression" {
  description = "EventBridge schedule that invokes ssosync."
  type        = string
  default     = "rate(15 minutes)"
}

variable "ssosync_log_level" {
  description = "Logging level for ssosync (trace, debug, info, warn, error)."
  type        = string
  default     = "info"
  validation {
    condition     = contains(["trace", "debug", "info", "warn", "error"], var.ssosync_log_level)
    error_message = "ssosync_log_level must be one of trace, debug, info, warn, or error."
  }
}

variable "ssosync_log_format" {
  description = "Log format for ssosync output."
  type        = string
  default     = "json"
  validation {
    condition     = contains(["json", "text"], var.ssosync_log_format)
    error_message = "ssosync_log_format must be either json or text."
  }
}

variable "ssosync_memory_size" {
  description = "Memory size (MB) assigned to the ssosync Lambda."
  type        = number
  default     = 512
  validation {
    condition     = var.ssosync_memory_size >= 128 && var.ssosync_memory_size <= 10240
    error_message = "ssosync_memory_size must be between 128 and 10240 MB."
  }
}

variable "ssosync_timeout" {
  description = "Timeout in seconds for the ssosync Lambda."
  type        = number
  default     = 300
  validation {
    condition     = var.ssosync_timeout >= 1 && var.ssosync_timeout <= 900
    error_message = "ssosync_timeout must be between 1 and 900 seconds."
  }
}

variable "ssosync_sync_method" {
  description = "Synchronization mode supported by ssosync."
  type        = string
  default     = "groups"
  validation {
    condition     = contains(["groups", "users_groups"], var.ssosync_sync_method)
    error_message = "ssosync_sync_method must be either groups or users_groups."
  }
}

variable "ssosync_dry_run" {
  description = "If true ssosync runs in dry-run mode."
  type        = bool
  default     = false
}

variable "ssosync_sync_suspended" {
  description = "Controls whether suspended users that match filters are synchronized."
  type        = string
  default     = "ignore"
  validation {
    condition     = contains(["ignore", "sync"], var.ssosync_sync_suspended)
    error_message = "ssosync_sync_suspended must be either ignore or sync."
  }
}

variable "ssosync_google_group_match" {
  description = "Google Workspace group filter used by ssosync."
  type        = string
  default     = "*"
}

variable "ssosync_google_user_match" {
  description = "Google Workspace user filter used by ssosync."
  type        = string
  default     = ""
}

variable "ssosync_ignore_groups" {
  description = "Comma-separated Google Workspace groups to ignore."
  type        = string
  default     = ""
}

variable "ssosync_ignore_users" {
  description = "Comma-separated Google Workspace users to ignore."
  type        = string
  default     = ""
}

variable "ssosync_include_groups" {
  description = "Comma-separated Google Workspace groups to include when using the users_groups sync method."
  type        = string
  default     = ""
}

variable "ssosync_precache_org_units" {
  description = "Comma-separated list of Google org units to pre-cache or '/' for the whole directory."
  type        = string
  default     = "/"
}

variable "ssosync_auto_assign_enabled" {
  description = "Automatically assign newly synced groups to a target AWS account and permission set."
  type        = bool
  default     = false
}

variable "ssosync_auto_assign_account_id" {
  description = "AWS account ID (12 digits) that should receive automatic group assignments."
  type        = string
  default     = ""
  validation {
    condition     = var.ssosync_auto_assign_enabled == false || can(regex("^\\d{12}$", var.ssosync_auto_assign_account_id))
    error_message = "Provide a 12 digit AWS account ID when ssosync_auto_assign_enabled is true."
  }
}

variable "ssosync_auto_assign_permission_set_arn" {
  description = "Permission set ARN that new groups should receive when auto-assignment is enabled."
  type        = string
  default     = ""
  validation {
    condition     = var.ssosync_auto_assign_enabled == false || trimspace(var.ssosync_auto_assign_permission_set_arn) != ""
    error_message = "Provide a permission set ARN when ssosync_auto_assign_enabled is true."
  }
}

variable "ssosync_auto_assign_group_prefix" {
  description = "Only groups whose display names start with this prefix will be auto-assigned (leave empty to match all)."
  type        = string
  default     = "aws-"
}

variable "ssosync_auto_assign_google_customer_id" {
  description = "Google Workspace customer ID used when querying the Admin SDK (use 'my_customer' for the primary)."
  type        = string
  default     = "my_customer"
}

variable "ssosync_auto_assign_google_schema" {
  description = "Name of the custom group schema that stores AWS assignment metadata."
  type        = string
  default     = "AWSAccess"
}

variable "ssosync_auto_assign_google_account_field" {
  description = "Field name inside the Google schema that stores the AWS account ID."
  type        = string
  default     = "awsAccountId"
}

variable "ssosync_auto_assign_google_permission_set_field" {
  description = "Field name inside the Google schema that stores the IAM Identity Center permission set ARN."
  type        = string
  default     = "awsPermissionSetArn"
}

variable "ssosync_auto_assign_fallback_secret_arn" {
  description = "Optional Secrets Manager ARN containing a JSON map of group display names to account/permission-set pairs."
  type        = string
  default     = null
}

variable "ssosync_auto_assign_account_tokens" {
  description = "Map of short tokens (derived from group names) to AWS account IDs. When a group's name contains one of these tokens, the corresponding account ID is used."
  type        = map(string)
  default     = {}
}

variable "ssosync_auto_assign_permission_set_tokens" {
  description = "Map of short tokens (derived from group names) to IAM Identity Center permission-set ARNs."
  type        = map(string)
  default     = {}
}

variable "ssosync_semantic_version" {
  description = "Semantic version of the SSOSync application to deploy from the Serverless Application Repository."
  type        = string
  default     = "2.3.5"
}

variable "google_service_account_enabled" {
  description = "Set to true to let Terraform create a Google service account for ssosync."
  type        = bool
  default     = false
}

variable "google_workspace_enabled" {
  description = "Manage Google Workspace resources (custom schema, groups, and memberships) via Terraform."
  type        = bool
  default     = false
}

variable "google_workspace_credentials_file" {
  description = "Path to the Google service-account JSON used for Workspace automation."
  type        = string
  default     = ""
}

variable "google_workspace_admin_email" {
  description = "Workspace admin email the service account should impersonate."
  type        = string
  default     = ""
}

variable "google_workspace_customer_id" {
  description = "Workspace customer ID (use 'my_customer' for the primary)."
  type        = string
  default     = "my_customer"
}

variable "google_project_id" {
  description = "GCP project ID where the ssosync service account should live."
  type        = string
  default     = ""
  validation {
    condition     = var.google_service_account_enabled == false || trimspace(var.google_project_id) != ""
    error_message = "google_project_id must be set when google_service_account_enabled is true."
  }
}

variable "google_sa_account_id" {
  description = "Account ID (short name) for the ssosync service account."
  type        = string
  default     = "ssosync"
}

variable "google_sa_display_name" {
  description = "Display name for the ssosync service account."
  type        = string
  default     = "AWS SSOSync Service Account"
}

variable "google_sa_description" {
  description = "Description applied to the ssosync service account."
  type        = string
  default     = "Service account used by AWS SSOSync for Google Workspace directory sync."
}

variable "google_sa_create_key" {
  description = "If true, Terraform will create a service account key (stored in state)."
  type        = bool
  default     = false
}

variable "google_sa_key_rotation_id" {
  description = "Optional value used to rotate the generated service account key (changes force a new key)."
  type        = string
  default     = ""
}

variable "google_workspace_groups" {
  description = "Map of Google Workspace groups to create and annotate for AWS auto-assignment."
  type = map(object({
    email                  = string
    display_name           = optional(string)
    description            = optional(string, "")
    members                = optional(list(string), [])
    aliases                = optional(list(string), [])
    aws_account_id         = string
    aws_permission_set_arn = string
  }))
  default = {}
}

data "aws_ami" "ubuntu" {
  most_recent = true
  owners      = ["099720109477"] # Canonical

  filter {
    name   = "name"
    values = ["ubuntu/images/hvm-ssd/ubuntu-jammy-22.04-amd64-server-*"]
  }

  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }
}

data "aws_vpc" "default" {
  default = true
}

data "aws_subnets" "default" {
  filter {
    name   = "vpc-id"
    values = [data.aws_vpc.default.id]
  }

  filter {
    name   = "default-for-az"
    values = ["true"]
  }
}

data "aws_ssoadmin_instances" "identity_center" {}

data "aws_secretsmanager_secret" "ssosync" {
  for_each = var.ssosync_enabled && var.ssosync_secret_arns == null ? var.ssosync_secret_names : {}
  name     = each.value
}

data "archive_file" "ssosync_auto_assign" {
  type        = "zip"
  source_dir  = "${path.module}/lambda/assign_group"
  output_path = "${path.module}/lambda/assign_group.zip"
}

locals {
  identity_store_id            = try(data.aws_ssoadmin_instances.identity_center.identity_store_ids[0], null)
  identity_center_instance_arn = try(data.aws_ssoadmin_instances.identity_center.arns[0], null)
  dcv_count                    = var.dcv_enabled ? 1 : 0

  ssosync_discovered_secret_arns = var.ssosync_secret_arns == null ? {
    google_credentials = try(data.aws_secretsmanager_secret.ssosync["google_credentials"].arn, null)
    google_admin_email = try(data.aws_secretsmanager_secret.ssosync["google_admin_email"].arn, null)
    scim_endpoint      = try(data.aws_secretsmanager_secret.ssosync["scim_endpoint"].arn, null)
    scim_token         = try(data.aws_secretsmanager_secret.ssosync["scim_token"].arn, null)
    region             = try(data.aws_secretsmanager_secret.ssosync["region"].arn, null)
    identity_store_id  = try(data.aws_secretsmanager_secret.ssosync["identity_store_id"].arn, null)
  } : null

  ssosync_secret_arn_order = var.ssosync_secret_arns != null ? [
    var.ssosync_secret_arns.google_credentials,
    var.ssosync_secret_arns.google_admin_email,
    var.ssosync_secret_arns.scim_endpoint,
    var.ssosync_secret_arns.scim_token,
    var.ssosync_secret_arns.region,
    var.ssosync_secret_arns.identity_store_id,
    ] : (
    local.ssosync_discovered_secret_arns == null ? [] : [
      local.ssosync_discovered_secret_arns.google_credentials,
      local.ssosync_discovered_secret_arns.google_admin_email,
      local.ssosync_discovered_secret_arns.scim_endpoint,
      local.ssosync_discovered_secret_arns.scim_token,
      local.ssosync_discovered_secret_arns.region,
      local.ssosync_discovered_secret_arns.identity_store_id,
    ]
  )

  ssosync_has_all_secrets    = length(local.ssosync_secret_arn_order) == 6 && alltrue([for arn in local.ssosync_secret_arn_order : arn != null])
  ssosync_cross_stack_config = local.ssosync_has_all_secrets ? join(",", local.ssosync_secret_arn_order) : null

  ssosync_deploy = var.ssosync_enabled && local.ssosync_cross_stack_config != null

  ssosync_parameter_base = local.ssosync_cross_stack_config == null ? {} : {
    DeployPattern      = "App only"
    CrossStackConfig   = local.ssosync_cross_stack_config
    ScheduleExpression = var.ssosync_schedule_expression
    LogLevel           = var.ssosync_log_level
    LogFormat          = var.ssosync_log_format
    MemorySize         = tostring(var.ssosync_memory_size)
    TimeOut            = tostring(var.ssosync_timeout)
    SyncMethod         = var.ssosync_sync_method
    DryRun             = var.ssosync_dry_run ? "dry-run" : "live"
    SyncSuspended      = var.ssosync_sync_suspended
    PrecacheOrgUnits   = var.ssosync_precache_org_units
  }

  ssosync_parameter_optionals = merge(
    var.ssosync_function_name != "" ? { FunctionName = var.ssosync_function_name } : {},
    var.ssosync_google_group_match != "*" ? { GoogleGroupMatch = var.ssosync_google_group_match } : {},
    var.ssosync_google_user_match != "" ? { GoogleUserMatch = var.ssosync_google_user_match } : {},
    var.ssosync_ignore_groups != "" ? { IgnoreGroups = var.ssosync_ignore_groups } : {},
    var.ssosync_ignore_users != "" ? { IgnoreUsers = var.ssosync_ignore_users } : {},
    var.ssosync_include_groups != "" ? { IncludeGroups = var.ssosync_include_groups } : {}
  )

  ssosync_google_credentials_secret_arn = var.ssosync_secret_arns != null ? var.ssosync_secret_arns.google_credentials : try(data.aws_secretsmanager_secret.ssosync["google_credentials"].arn, null)
  ssosync_google_admin_email_secret_arn = var.ssosync_secret_arns != null ? var.ssosync_secret_arns.google_admin_email : try(data.aws_secretsmanager_secret.ssosync["google_admin_email"].arn, null)
  ssosync_auto_assign_secret_arns = [
    for arn in [
      local.ssosync_google_credentials_secret_arn,
      local.ssosync_google_admin_email_secret_arn,
      var.ssosync_auto_assign_fallback_secret_arn
    ] : arn if arn != null
  ]

  workspace_groups = var.google_workspace_enabled ? var.google_workspace_groups : {}
  workspace_group_display_names = {
    for key, cfg in local.workspace_groups :
    key => (try(cfg.display_name, null) != null ? cfg.display_name : key)
  }
  workspace_group_members_flat = flatten([
    for group_key, cfg in local.workspace_groups : [
      for member in lookup(cfg, "members", []) : {
        key          = "${group_key}:${member}"
        group_key    = group_key
        member_email = member
        role         = "MEMBER"
      }
    ]
  ])
  workspace_group_members = {
    for entry in local.workspace_group_members_flat : entry.key => entry
  }
  workspace_group_mappings = {
    for group_key, cfg in local.workspace_groups :
    local.workspace_group_display_names[group_key] => {
      account_id         = cfg.aws_account_id
      permission_set_arn = cfg.aws_permission_set_arn
    }
    if trimspace(cfg.aws_account_id) != "" && trimspace(cfg.aws_permission_set_arn) != ""
  }
  workspace_group_mapping_json        = jsonencode(local.workspace_group_mappings)
  workspace_generated_fallback_secret = var.google_workspace_enabled && length(local.workspace_group_mappings) > 0 && var.ssosync_auto_assign_fallback_secret_arn == null

  ssosync_parameters = merge(local.ssosync_parameter_base, local.ssosync_parameter_optionals)
}

resource "tls_private_key" "dcv_key" {
  count     = local.dcv_count
  algorithm = "RSA"
  rsa_bits  = 2048
}

resource "aws_key_pair" "dcv_key" {
  count      = local.dcv_count
  key_name   = "dcv-ap-southeast-2"
  public_key = tls_private_key.dcv_key[count.index].public_key_openssh
}

resource "aws_security_group" "dcv" {
  count       = local.dcv_count
  name        = "dcv-open-access"
  description = "Ingress for SSH and NICE DCV"
  vpc_id      = data.aws_vpc.default.id

  ingress {
    description = "SSH"
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  ingress {
    description = "NICE DCV"
    from_port   = 8443
    to_port     = 8443
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  ingress {
    description = "NICE DCV QUIC"
    from_port   = 8443
    to_port     = 8443
    protocol    = "udp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "dcv-open-access"
  }
}

resource "aws_instance" "dcv" {
  count                       = local.dcv_count
  ami                         = data.aws_ami.ubuntu.id
  instance_type               = var.instance_type
  subnet_id                   = data.aws_subnets.default.ids[0]
  vpc_security_group_ids      = [aws_security_group.dcv[count.index].id]
  key_name                    = aws_key_pair.dcv_key[count.index].key_name
  associate_public_ip_address = true

  user_data = templatefile("${path.module}/user_data.sh.tmpl", {
    ubuntu_password = var.ubuntu_password
  })

  tags = {
    Name = "dcv-ubuntu"
  }
}

resource "google_service_account" "ssosync" {
  count        = var.google_service_account_enabled ? 1 : 0
  project      = var.google_project_id
  account_id   = var.google_sa_account_id
  display_name = var.google_sa_display_name
  description  = var.google_sa_description
}

resource "google_service_account_key" "ssosync" {
  count              = var.google_service_account_enabled && var.google_sa_create_key ? 1 : 0
  service_account_id = google_service_account.ssosync[0].name
  keepers = merge(
    {
      service_account = google_service_account.ssosync[0].name
    },
    var.google_sa_key_rotation_id != "" ? { rotation = var.google_sa_key_rotation_id } : {}
  )
}

resource "googleworkspace_group" "managed" {
  for_each = local.workspace_groups

  email       = each.value.email
  name        = local.workspace_group_display_names[each.key]
  description = lookup(each.value, "description", null)
  aliases     = lookup(each.value, "aliases", null)
}

resource "googleworkspace_group_member" "managed" {
  for_each = local.workspace_group_members

  group_id = googleworkspace_group.managed[each.value.group_key].id
  email    = each.value.member_email
  role     = each.value.role
}

locals {
  workspace_generated_fallback_secret_arn = null
  ssosync_auto_assign_secret_arns_extended = [
    for arn in local.ssosync_auto_assign_secret_arns : arn if arn != null
  ]
}

resource "aws_serverlessapplicationrepository_cloudformation_stack" "ssosync" {
  count            = local.ssosync_deploy ? 1 : 0
  name             = var.ssosync_stack_name
  application_id   = "arn:aws:serverlessrepo:us-east-2:004480582608:applications/SSOSync"
  semantic_version = var.ssosync_semantic_version
  capabilities     = ["CAPABILITY_IAM", "CAPABILITY_NAMED_IAM", "CAPABILITY_RESOURCE_POLICY", "CAPABILITY_AUTO_EXPAND"]
  parameters       = local.ssosync_parameters

  lifecycle {
    ignore_changes = [parameters]
  }
}

resource "aws_iam_role" "ssosync_auto_assign" {
  count       = var.ssosync_auto_assign_enabled ? 1 : 0
  name_prefix = "ssosync-auto-assign-"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Principal = {
          Service = "lambda.amazonaws.com"
        }
        Action = "sts:AssumeRole"
      }
    ]
  })
}

resource "aws_iam_role_policy" "ssosync_auto_assign" {
  count = var.ssosync_auto_assign_enabled ? 1 : 0
  role  = aws_iam_role.ssosync_auto_assign[0].id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = concat(
      [
        {
          Effect   = "Allow"
          Action   = ["logs:CreateLogGroup", "logs:CreateLogStream", "logs:PutLogEvents"]
          Resource = "*"
        },
        {
          Effect   = "Allow"
          Action   = ["identitystore:DescribeGroup", "identitystore:ListGroups"]
          Resource = "*"
        },
        {
          Effect = "Allow"
          Action = [
            "sso-admin:CreateAccountAssignment",
            "sso:CreateAccountAssignment",
            "sso:DescribeAccountAssignmentCreationStatus"
          ]
          Resource = "*"
        }
      ],
      length(local.ssosync_auto_assign_secret_arns_extended) > 0 ? [
        {
          Effect   = "Allow"
          Action   = ["secretsmanager:GetSecretValue"]
          Resource = local.ssosync_auto_assign_secret_arns_extended
        }
      ] : []
    )
  })
}

resource "aws_lambda_function" "ssosync_auto_assign" {
  count = var.ssosync_auto_assign_enabled ? 1 : 0

  function_name    = "ssosync-auto-assign"
  filename         = data.archive_file.ssosync_auto_assign.output_path
  source_code_hash = data.archive_file.ssosync_auto_assign.output_base64sha256
  runtime          = "python3.11"
  handler          = "handler.handler"
  timeout          = 60
  role             = aws_iam_role.ssosync_auto_assign[0].arn

  environment {
    variables = {
      TARGET_ACCOUNT_ID             = var.ssosync_auto_assign_account_id
      PERMISSION_SET_ARN            = var.ssosync_auto_assign_permission_set_arn
      IDENTITY_STORE_ID             = local.identity_store_id
      INSTANCE_ARN                  = local.identity_center_instance_arn
      GROUP_NAME_PREFIX             = var.ssosync_auto_assign_group_prefix
      GOOGLE_CREDENTIALS_SECRET_ARN = coalesce(local.ssosync_google_credentials_secret_arn, "")
      GOOGLE_ADMIN_EMAIL_SECRET_ARN = coalesce(local.ssosync_google_admin_email_secret_arn, "")
      GOOGLE_CUSTOMER_ID            = var.ssosync_auto_assign_google_customer_id
      GOOGLE_GROUP_SCHEMA           = var.ssosync_auto_assign_google_schema
      GOOGLE_ACCOUNT_FIELD          = var.ssosync_auto_assign_google_account_field
      GOOGLE_PERMISSION_SET_FIELD   = var.ssosync_auto_assign_google_permission_set_field
      FALLBACK_ASSIGNMENTS_SECRET_ARN = (
        var.ssosync_auto_assign_fallback_secret_arn != null ? var.ssosync_auto_assign_fallback_secret_arn :
        local.workspace_generated_fallback_secret_arn != null ? local.workspace_generated_fallback_secret_arn :
        ""
      )
      ACCOUNT_TOKEN_MAP    = jsonencode(var.ssosync_auto_assign_account_tokens)
      PERMISSION_TOKEN_MAP = jsonencode(var.ssosync_auto_assign_permission_set_tokens)
    }
  }
}

resource "aws_cloudwatch_event_rule" "ssosync_auto_assign_schedule" {
  count               = var.ssosync_auto_assign_enabled ? 1 : 0
  name                = "ssosync-auto-assign-schedule"
  description         = "Reconcile group assignments"
  schedule_expression = "rate(5 minutes)"
}

resource "aws_cloudwatch_event_target" "ssosync_auto_assign_target" {
  count     = var.ssosync_auto_assign_enabled ? 1 : 0
  rule      = aws_cloudwatch_event_rule.ssosync_auto_assign_schedule[0].name
  target_id = "ssosync-auto-assign"
  arn       = aws_lambda_function.ssosync_auto_assign[0].arn
}

resource "aws_lambda_permission" "ssosync_auto_assign_events" {
  count         = var.ssosync_auto_assign_enabled ? 1 : 0
  statement_id  = "AllowExecutionFromEventBridge"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.ssosync_auto_assign[0].function_name
  principal     = "events.amazonaws.com"
  source_arn    = aws_cloudwatch_event_rule.ssosync_auto_assign_schedule[0].arn
}

output "instance_public_dns" {
  description = "Public DNS name for the NICE DCV instance"
  value       = local.dcv_count > 0 ? aws_instance.dcv[0].public_dns : null
}

output "instance_public_ip" {
  description = "Public IPv4 address"
  value       = local.dcv_count > 0 ? aws_instance.dcv[0].public_ip : null
}

output "private_key_pem" {
  description = "PEM-encoded private key (store securely and chmod 600)"
  value       = local.dcv_count > 0 ? tls_private_key.dcv_key[0].private_key_pem : null
  sensitive   = true
}

output "identity_store_id" {
  description = "Identity Store ID discovered for IAM Identity Center"
  value       = local.identity_store_id
}

output "ssosync_function_arn" {
  description = "ARN of the deployed ssosync Lambda (null when ssosync is disabled)"
  value       = length(aws_serverlessapplicationrepository_cloudformation_stack.ssosync) > 0 ? aws_serverlessapplicationrepository_cloudformation_stack.ssosync[0].outputs["FunctionArn"] : null
}

output "ssosync_auto_assign_lambda_arn" {
  description = "ARN of the Lambda that auto-assigns synced groups (null when disabled)"
  value       = length(aws_lambda_function.ssosync_auto_assign) > 0 ? aws_lambda_function.ssosync_auto_assign[0].arn : null
}

output "google_service_account_email" {
  description = "Email of the Terraform-managed Google service account (null when disabled)"
  value       = var.google_service_account_enabled ? google_service_account.ssosync[0].email : null
}

output "google_service_account_private_key" {
  description = "Base64-encoded private key JSON for the Terraform-managed Google service account (set only when key creation is enabled)"
  value       = var.google_service_account_enabled && var.google_sa_create_key ? google_service_account_key.ssosync[0].private_key : null
  sensitive   = true
}
