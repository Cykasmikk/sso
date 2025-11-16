# JIT Access Automation Plan

## 1. Baseline (current state)
- `awslabs/ssosync` Serverless Application Repository stack (`serverlessrepo-ssosync-org`) is deployed in `us-east-1` under account `946594369323`. Lambda `serverlessrepo-ssosync-org-SSOSyncFunction-Hv3HLQ5udAau` syncs Google Workspace groups into IAM Identity Center every 5 minutes and logs successful `sync completed` runs.
- Auto-assignment Lambda `ssosync-auto-assign` listens for `identitystore:CreateGroup` (EventBridge rule `ssosync-auto-assign-schedule`) and currently assigns every matching `aws-*` group to account `211125379467` with permission set `arn:aws:sso:::permissionSet/ssoins-7223c5a670e73928/ps-6b89b4036df0928f`.
- Required Secrets Manager entries (`SSOSyncGoogleCredentials`, `SSOSyncGoogleAdminEmail`, `SSOSyncSCIMEndpointUrl`, `SSOSyncSCIMAccessToken`, `SSOSyncRegion`, `SSOSyncIdentityStoreID`) exist and feed the SAR stack.
- Validation via AWS CLI (`aws lambda get-function`, `aws events describe-rule`, `aws sso-admin list-account-assignments`) confirms Terraform state matches the deployed resources.

## 2. Desired capabilities
- Deliver Just-In-Time style access so Workspace groups automatically land in the correct AWS account + permission set without human intervention.
- Keep Google Workspace (via SCIM) as the source of truth and IAM Identity Center as the enforcement layer.
- Provide a single Terraform-driven workflow that creates Workspace groups, tracks memberships, and exposes authoritative AWS assignment metadata without brittle naming rules.

## 3. Architecture approach
1. **Group ingestion** - keep SSOSync unchanged so Workspace groups continue flowing into IAM Identity Center.
2. **Event trigger** - retain the EventBridge-to-Lambda pipeline reacting to Identity Store group creations/updates.
3. **Authoritative metadata** - Google Admin Directory API does not expose custom schema fields on groups (confirmed via the discovery document at `https://www.googleapis.com/discovery/v1/apis/admin/directory_v1/rest`, which lists `customSchemas` only on the `User` resource). Because we cannot store AWS mapping data inside the group object, Terraform will:
   - Manage Workspace groups (name, aliases, description, membership) via the `hashicorp/googleworkspace` provider so the repo remains end-to-end.
   - (Legacy option) Serialize AWS mapping data (group name -> `{account_id, permission_set_arn}`) into a dedicated AWS Secrets Manager secret as a fallback.  
   - **Default path:** use naming tokens (`aws-<account>-<role>`) via `ssosync_auto_assign_account_tokens` / `_permission_set_tokens`, so the Lambda resolves assignments dynamically without updating Terraform for each group.
4. **Assignment workflow** - Lambda reads the mapping secret (or default values) and calls `sso-admin:CreateAccountAssignment` / `DescribeAccountAssignmentCreationStatus` to grant access.
5. **Optional approvals / TTL** - future enhancements can feed TTL/approval metadata into the mapping secret or an external governance layer before Lambda consumes it.

## 4. Implementation tasks
1. **Workspace automation**
   - Enable the `googleworkspace` provider with a service account + impersonated admin.
   - Add Terraform resources for Workspace groups, aliases, and memberships (e.g., ensure `admin@cloudelevate.com.au` sits in `aws-developers-devops`).
2. **Mapping materialization**
   - (Complete) Token maps now drive assignments. Generated Secrets Manager data is optional/legacy.
3. **Lambda configuration**
   - Lambda parses naming tokens after schema and fallback checks; prefix filters and logging remain in place.
4. **Testing & validation**
   - Unit test the mapping serialization and Lambda fallback parsing.
   - Deploy to a sandbox, create a Terraform-defined Workspace group (e.g., `aws-developers-devops`), run SSOSync, and verify:
     - Group appears in IAM Identity Center.
     - Lambda logs show naming tokens being detected and the resulting account/permission set (e.g., PowerUserAccess via `devops` token).
     - `aws sso-admin list-account-assignments` shows the specified account + permission set (e.g., RJC-TRAINING-AWS-DEV / PowerUserAccess role).
5. **Operational runbook**
   - Document how to add/remove Workspace groups via Terraform, how the mapping secret is produced, and how to validate assignments end-to-end.
   - Capture the API limitation (no group custom schemas) so future maintainers know why the secret remains the authoritative mapping source.

This revised plan keeps the proven SSOSync + auto-assignment foundation while using Terraform-managed Workspace groups and an AWS-managed mapping secret to deliver a one-shot provisioning workflow despite the current Google API limitations.
