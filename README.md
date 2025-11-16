# SSOSync Deployment Overview

This repo contains the infrastructure and runbook used to synchronize Google Workspace groups into AWS IAM Identity Center using [awslabs/ssosync](https://github.com/awslabs/ssosync).

## Components

- **Terraform (`main.tf`)** provisions:
  - EC2/DCV host (optional via `dcv_enabled`)
  - Data sources for Identity Center (`aws_ssoadmin_instances`)
  - SSOSync air‑gapped deployment via the AWS Serverless Application Repository (`aws_serverlessapplicationrepository_cloudformation_stack`)
  - Google service-account resources (optional) and helper outputs
  - Optional auto-assignment Lambda that periodically reconciles group assignments to a target account/permission set
  - Secrets-driven configuration so sensitive values never enter state
- **Secrets Manager (us-east-1)** stores the six values SSOSync needs:
  - `SSOSyncGoogleCredentials` (service-account JSON)
  - `SSOSyncGoogleAdminEmail`
  - `SSOSyncSCIMEndpointUrl`
  - `SSOSyncSCIMAccessToken`
  - `SSOSyncRegion`
  - `SSOSyncIdentityStoreID`
- **Lambda schedule** (the SAR template) runs every 15 minutes by default (`ssosync_schedule_expression`).
- **CLI binary** (`ssosync`) can be run manually for dry runs or emergency syncs.

## Prerequisites

1. **AWS**
   - IAM Identity Center enabled in `us-east-1`.
   - IAM Identity Center SCIM endpoint + access token.
   - AWS CLI profile with permissions to manage Secrets Manager, Lambda, SAR, Identity Store (e.g., `AWS_PROFILE=ce-mgmt`).
2. **Google Workspace**
   - Super Admin account (e.g., `admin@cloudelevate.com.au`).
   - Service account with Admin SDK Directory API + domain-wide delegation.
   - API client entry in Admin Console (Security → API Controls → Domain-wide Delegation) granting scopes:
     - `https://www.googleapis.com/auth/admin.directory.user.readonly`
     - `https://www.googleapis.com/auth/admin.directory.userschema.readonly`
     - `https://www.googleapis.com/auth/admin.directory.group.readonly`
     - `https://www.googleapis.com/auth/admin.directory.group.member.readonly`

### Organization Policy Change (GCP)

Google enforced `constraints/iam.disableServiceAccountKeyCreation` and the managed version `constraints/iam.managed.disableServiceAccountKeyCreation`, blocking service-account key creation. To generate the JSON key for SSOSync we:

1. Temporarily set both org policies to `enforce: false`:
   ```yaml
   # keys/org-policy.yaml
   name: organizations/413382473775/policies/iam.disableServiceAccountKeyCreation
   spec:
     rules:
       - enforce: false
   ```
   ```yaml
   # keys/policy.yaml
   name: organizations/413382473775/policies/iam.managed.disableServiceAccountKeyCreation
   spec:
     rules:
       - enforce: false
   ```
2. Applied each with `gcloud org-policies set-policy ...`.
3. Created the service-account key.
4. (Optional but recommended) Re-enabled the policies after the secret was stored.

You must have the `roles/orgpolicy.policyAdmin` role to make these changes, or coordinate with the team that does.

## Setup Steps

1. **Terraform variables**
   - `ssosync.auto.tfvars` contains everything needed to deploy SSOSync and (optionally) the Google service account.
   - Set `ssosync_enabled = true`, point `ssosync_secret_arns` at your Secrets Manager entries, and (if using the Terraform-managed SA) set `google_service_account_enabled = true`.
2. **Terraform apply**
   ```bash
   terraform init
   terraform plan
   terraform apply
   ```
   This deploys the SAR stack (`ssosync-org`), EventBridge schedule, and any optional infrastructure (DCV, GCP SA).
3. **(Optional) Enable auto-assignment**
   - Set `ssosync_auto_assign_enabled = true`, `ssosync_auto_assign_account_id`, `ssosync_auto_assign_permission_set_arn`, and (optionally) `ssosync_auto_assign_group_prefix` in your tfvars. You can also override the Google Workspace schema/field names via `ssosync_auto_assign_google_*` variables if your org chose different labels.
   - Provide `ssosync_auto_assign_fallback_secret_arn` that points to a Secrets Manager JSON payload shaped like:
     ```json
     {
       "aws-admins": {"account_id": "123456789012", "permission_set_arn": "arn:aws:sso:::permissionSet/..."},
       "aws-prod-devops": {"account_id": "098765432109", "permission_set_arn": "arn:aws:sso:::permissionSet/..."}
     }
     ```
     When `google_workspace_enabled = true`, Terraform builds this secret automatically from `google_workspace_groups`. If you manage it yourself, keep the structure identical.
   - (Optional) Configure naming tokens so groups can self-route based on their names. Define `ssosync_auto_assign_account_tokens` (token → AWS account ID) and `ssosync_auto_assign_permission_set_tokens` (token → permission-set ARN). When a group named `aws-<account-token>-<role-token>-something` appears, the Lambda automatically finds the matching account + permission set without additional Terraform changes.
   - **Naming convention details:** After stripping the prefix (default `aws-`), the Lambda lowercases the name, splits on `-`, and looks for tokens contained in `ssosync_auto_assign_account_tokens` / `_permission_set_tokens`. Exact matches win; if none are found, the Lambda tries partial matches (e.g., token `dev` will match `developers`). Example:
     ```hcl
     ssosync_auto_assign_account_tokens = {
       dev    = "211125379467"
       prod   = "123456789012"
     }
     ssosync_auto_assign_permission_set_tokens = {
       devops   = "arn:aws:sso:::permissionSet/.../ps-aaa"
       readonly = "arn:aws:sso:::permissionSet/.../ps-bbb"
     }
     ```
     - Group `aws-dev-devops-platform` → account `211125379467`, permission set `ps-aaa`.
     - Group `aws-prod-readonly-analytics` → account `123456789012`, permission set `ps-bbb`.
     If no tokens match, the Lambda falls back to Google schema → fallback secret → default `ssosync_auto_assign_account_id` / `_permission_set_arn`.
   - Re-run `terraform apply`. This creates:
     - `lambda/assign_group` Python Lambda
     - EventBridge rule listening for `identitystore:CreateGroup` CloudTrail events
     - IAM role/policy + Lambda permissions
   - Only groups whose display names match the prefix (default `aws-`) are considered, but the actual target account + permission set now comes from the Google schema (or the optional fallback/on-default values).
4. **(Optional) Manage Workspace groups via Terraform**
   - Set `google_workspace_enabled = true`, point `google_workspace_credentials_file` at a Workspace service-account JSON (with Admin SDK + domain-wide delegation), and set `google_workspace_admin_email` to the impersonated admin.
   - Use `google_workspace_groups` to declare groups, members, and AWS mappings. Terraform creates the Workspace group, adds members (e.g., `admin@cloudelevate.com.au`), and simultaneously writes the `{account_id, permission_set_arn}` map into an AWS Secrets Manager secret.
   - When `ssosync_auto_assign_fallback_secret_arn` is left null, Terraform wires the generated secret into the Lambda automatically. This delivers an end-to-end workflow: Workspace group → SSOSync → IAM Identity Center assignment with no manual mapping steps.
4. **Populate secrets**
   ```bash
   aws secretsmanager update-secret --profile ce-mgmt --region us-east-1 \
     --secret-id SSOSyncGoogleCredentials \
     --secret-string "$(cat keys/awssync-477722-97ac440f5421.json)"
   ```
   Repeat for the other five secrets (admin email, SCIM URL, SCIM token, region, identity store).
5. **Verify Lambda runs**
   ```bash
   aws lambda invoke \
     --function-name serverlessrepo-ssosync-org-SSOSyncFunction-<suffix> \
     --profile ce-mgmt --region us-east-1 \
     output.json

   aws logs tail /aws/lambda/serverlessrepo-ssosync-org-SSOSyncFunction-<suffix> \
     --follow --profile ce-mgmt --region us-east-1
   ```
   Logs should show `sync completed` with no fatal errors.
6. **(Optional) CLI dry run**
   ```bash
   AWS_PROFILE=ce-mgmt ssosync \
     -u admin@cloudelevate.com.au \
     -c keys/awssync-477722-97ac440f5421.json \
     -r us-east-1 \
     -i d-90678b8fb0 \
     -e https://scim.us-east-1.amazonaws.com/f3v315049a5-a6ff-4a42-b696-e68b90fbe9cb/scim/v2 \
     -t <SCIM_TOKEN> \
     --log-level info \
     --dry-run
   ```
   Remove `--dry-run` for actual changes.

## Operations

- **Schedule:** default `rate(15 minutes)` (change `ssosync_schedule_expression` to adjust).
- **Monitoring:** CloudWatch Logs group `/aws/lambda/serverlessrepo-ssosync-org-SSOSyncFunction-*`.
- **Manual runs:** Use the CLI command above or `aws lambda invoke`.
- **Auto-assignment Lambda:** CloudWatch Logs `/aws/lambda/ssosync-auto-assign`; runs on a schedule (default every 5 minutes) to reconcile groups that match the prefix and assign them to whichever account + permission set is defined in the Google schema or fallback secret (Terraform-managed when `google_workspace_enabled = true`). Review logs for groups missing metadata.
- **Ignore lists:** Use `ssosync_ignore_users`, `ssosync_ignore_groups`, or CLI `--ignore-users/--ignore-groups` to prevent deletions.
- **Rotation:** Update Secrets Manager entries (JSON, SCIM token) whenever credentials change; Lambda picks up new values automatically.

## Troubleshooting Tips

- `ResourceNotFoundException` for secrets → ensure each `SSOSync*` secret exists and contains raw strings (no extra quotes).
- `invalid impersonation "sub"` → service account not authorized to impersonate the admin email; confirm domain-wide delegation is configured for the correct tenant.
- `no EC2 IMDS role found` when running CLI → set `AWS_PROFILE`/`AWS_ACCESS_KEY_ID` etc. before running ssosync.
- `Key creation is not allowed` → org policy `iam.disableServiceAccountKeyCreation` still enforced; disable it temporarily or use workload identity federation as an alternative.

## Housekeeping

- After confirming Lambda automation works, re-enable any org policies you relaxed.
- Keep `keys/` out of version control (already ignored) and rotate secrets periodically.
- Update this README if schedules, scopes, or policy steps change.

With secrets in place and the SAR stack deployed, SSOSync now runs on a 15-minute cadence and keeps Google Workspace groups mirrored into IAM Identity Center automatically. Use the CLI for spot checks or emergency syncs.
