import base64
import json
import logging
import os
import re
from typing import Dict, Optional

import boto3
from botocore.exceptions import BotoCoreError, ClientError

from google_directory import GoogleDirectoryClient

logger = logging.getLogger()
logger.setLevel(logging.INFO)

IDENTITY_STORE_ID = os.environ["IDENTITY_STORE_ID"]
INSTANCE_ARN = os.environ["INSTANCE_ARN"]
DEFAULT_TARGET_ACCOUNT_ID = os.environ.get("TARGET_ACCOUNT_ID", "").strip()
DEFAULT_PERMISSION_SET_ARN = os.environ.get("PERMISSION_SET_ARN", "").strip()
GROUP_NAME_PREFIX = os.environ.get("GROUP_NAME_PREFIX", "").strip()
GROUP_NAME_PREFIX_LOWER = GROUP_NAME_PREFIX.lower()
GOOGLE_CREDENTIALS_SECRET_ARN = os.environ.get("GOOGLE_CREDENTIALS_SECRET_ARN", "").strip()
GOOGLE_ADMIN_EMAIL_SECRET_ARN = os.environ.get("GOOGLE_ADMIN_EMAIL_SECRET_ARN", "").strip()
GOOGLE_CUSTOMER_ID = os.environ.get("GOOGLE_CUSTOMER_ID", "my_customer").strip()
GOOGLE_GROUP_SCHEMA = os.environ.get("GOOGLE_GROUP_SCHEMA", "AWSAccess").strip()
GOOGLE_ACCOUNT_FIELD = os.environ.get("GOOGLE_ACCOUNT_FIELD", "awsAccountId").strip()
GOOGLE_PERMISSION_SET_FIELD = os.environ.get("GOOGLE_PERMISSION_SET_FIELD", "awsPermissionSetArn").strip()
FALLBACK_ASSIGNMENTS_SECRET_ARN = os.environ.get("FALLBACK_ASSIGNMENTS_SECRET_ARN", "").strip()
ACCOUNT_TOKEN_MAP = json.loads(os.environ.get("ACCOUNT_TOKEN_MAP", "{}") or "{}")
PERMISSION_TOKEN_MAP = json.loads(os.environ.get("PERMISSION_TOKEN_MAP", "{}") or "{}")

identitystore = boto3.client("identitystore")
sso_admin = boto3.client("sso-admin")
secretsmanager = boto3.client("secretsmanager")

_google_client: Optional[GoogleDirectoryClient] = None
_fallback_assignments: Optional[Dict[str, Dict[str, str]]] = None


def handler(_event, _context):
    logger.info("Reconciling group assignments")

    paginator = identitystore.get_paginator("list_groups")
    for page in paginator.paginate(IdentityStoreId=IDENTITY_STORE_ID):
        for group in page.get("Groups", []):
            group_id = group["GroupId"]
            group_name = (group.get("DisplayName") or "").strip()
            normalized_name = group_name.lower()

            if GROUP_NAME_PREFIX and not normalized_name.startswith(GROUP_NAME_PREFIX_LOWER):
                continue

            tokens_source = normalized_name[len(GROUP_NAME_PREFIX_LOWER):] if GROUP_NAME_PREFIX else normalized_name

            assignment = resolve_assignment(group_name, tokens_source)
            if not assignment:
                logger.info("Skipping %s (%s) - no mapping available", group_name, group_id)
                continue

            request_account_id = assignment["account_id"]
            permission_set_arn = assignment["permission_set_arn"]

            try:
                sso_admin.create_account_assignment(
                    InstanceArn=INSTANCE_ARN,
                    TargetType="AWS_ACCOUNT",
                    TargetId=request_account_id,
                    PermissionSetArn=permission_set_arn,
                    PrincipalType="GROUP",
                    PrincipalId=group_id,
                )
                logger.info(
                    "Assignment requested for %s (%s) -> account %s / permission set %s",
                    group_name,
                    group_id,
                    request_account_id,
                    permission_set_arn,
                )
            except ClientError as exc:
                if exc.response["Error"]["Code"] in ("ConflictException", "AccountAssignmentAlreadyExists"):
                    logger.info(
                        "Assignment already exists for %s (%s) -> account %s / permission set %s",
                        group_name,
                        group_id,
                        request_account_id,
                        permission_set_arn,
                    )
                else:
                    logger.error("Failed assignment for %s (%s): %s", group_name, group_id, exc)


def resolve_assignment(group_name: str, tokens_source: str) -> Optional[Dict[str, str]]:
    google_client = build_google_client()
    if google_client:
        try:
            assignment = google_client.resolve_assignment(group_name)
            if assignment:
                logger.info("Using Google schema for %s (%s)", group_name, assignment)
                return assignment
        except Exception as exc:  # pylint: disable=broad-except
            logger.error("Google schema lookup failed for %s: %s", group_name, exc)

    fallback_assignments = load_fallback_assignments()
    if fallback_assignments and group_name in fallback_assignments:
        assignment = fallback_assignments[group_name]
        logger.info("Using fallback mapping for %s (%s)", group_name, assignment)
        return assignment

    token_assignment = resolve_assignment_from_tokens(tokens_source)
    if token_assignment:
        logger.info("Using naming tokens for %s (%s)", group_name, token_assignment)
        return token_assignment

    if DEFAULT_TARGET_ACCOUNT_ID and DEFAULT_PERMISSION_SET_ARN:
        return {
            "account_id": DEFAULT_TARGET_ACCOUNT_ID,
            "permission_set_arn": DEFAULT_PERMISSION_SET_ARN,
        }
    return None


def build_google_client() -> Optional[GoogleDirectoryClient]:
    global _google_client  # pylint: disable=global-statement
    if _google_client is not None:
        return _google_client

    if not GOOGLE_CREDENTIALS_SECRET_ARN or not GOOGLE_ADMIN_EMAIL_SECRET_ARN:
        logger.warning("Google secrets not configured; skipping schema lookups")
        _google_client = None
        return None

    credentials_payload = fetch_secret_string(GOOGLE_CREDENTIALS_SECRET_ARN)
    admin_email = (fetch_secret_string(GOOGLE_ADMIN_EMAIL_SECRET_ARN) or "").strip()
    if not credentials_payload or not admin_email:
        logger.warning("Google credentials/admin email missing; skipping schema lookups")
        _google_client = None
        return None

    credentials_info = json.loads(credentials_payload)
    _google_client = GoogleDirectoryClient(
        credentials_info=credentials_info,
        subject=admin_email,
        customer_id=GOOGLE_CUSTOMER_ID,
        schema_name=GOOGLE_GROUP_SCHEMA,
        account_field=GOOGLE_ACCOUNT_FIELD,
        permission_set_field=GOOGLE_PERMISSION_SET_FIELD,
    )
    return _google_client


def load_fallback_assignments() -> Dict[str, Dict[str, str]]:
    global _fallback_assignments  # pylint: disable=global-statement
    if _fallback_assignments is not None:
        return _fallback_assignments

    if not FALLBACK_ASSIGNMENTS_SECRET_ARN:
        _fallback_assignments = {}
        return _fallback_assignments

    secret_payload = fetch_secret_string(FALLBACK_ASSIGNMENTS_SECRET_ARN)
    if not secret_payload:
        logger.warning("Fallback secret %s empty", FALLBACK_ASSIGNMENTS_SECRET_ARN)
        _fallback_assignments = {}
        return _fallback_assignments

    try:
        raw_assignments = json.loads(secret_payload)
    except json.JSONDecodeError as exc:
        logger.error("Invalid JSON in fallback secret: %s", exc)
        raw_assignments = {}

    parsed: Dict[str, Dict[str, str]] = {}
    for group_name, values in raw_assignments.items():
        account_id = (values or {}).get("account_id")
        permission_set_arn = (values or {}).get("permission_set_arn")
        if account_id and permission_set_arn:
            parsed[group_name] = {
                "account_id": account_id,
                "permission_set_arn": permission_set_arn,
            }
    _fallback_assignments = parsed
    return _fallback_assignments


def resolve_assignment_from_tokens(tokens_source: str) -> Optional[Dict[str, str]]:
    if not tokens_source:
        return None

    sanitized = re.sub(r"[^a-z0-9-]", "-", tokens_source.lower()).strip("-")
    if not sanitized:
        return None

    tokens = [token for token in sanitized.split("-") if token]
    account_id = _match_token(tokens, ACCOUNT_TOKEN_MAP)
    permission_set_arn = _match_token(tokens, PERMISSION_TOKEN_MAP)

    if account_id and permission_set_arn:
        return {"account_id": account_id, "permission_set_arn": permission_set_arn}
    return None


def _match_token(tokens: list[str], mapping: Dict[str, str]) -> Optional[str]:
    if not mapping:
        return None
    # Exact match (first match wins based on token order)
    for token in tokens:
        if token in mapping:
            return mapping[token]
    # Fuzzy match: allow partial overlap (e.g., "developers" should match token "dev")
    sorted_keys = sorted(mapping.keys(), key=len, reverse=True)
    for token in tokens:
        for key in sorted_keys:
            if token.startswith(key) or key.startswith(token):
                return mapping[key]
    return None


def fetch_secret_string(secret_arn: str) -> Optional[str]:
    if not secret_arn:
        return None
    try:
        response = secretsmanager.get_secret_value(SecretId=secret_arn)
    except (ClientError, BotoCoreError) as exc:
        logger.error("Unable to read secret %s: %s", secret_arn, exc)
        return None

    if "SecretString" in response:
        return response["SecretString"]

    binary_secret = response.get("SecretBinary")
    if binary_secret:
        return base64.b64decode(binary_secret).decode("utf-8")
    return None
