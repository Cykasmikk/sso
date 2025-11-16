import logging
from typing import Dict, Optional

from google.auth.transport.requests import AuthorizedSession
from google.oauth2 import service_account

LOGGER = logging.getLogger(__name__)

SCOPES = ["https://www.googleapis.com/auth/admin.directory.group.readonly"]
GROUPS_ENDPOINT = "https://admin.googleapis.com/admin/directory/v1/groups"


class GoogleDirectoryClient:
    """Fetches Google Workspace group metadata (custom schema) for AWS mappings."""

    def __init__(
        self,
        credentials_info: Dict[str, str],
        subject: str,
        customer_id: str,
        schema_name: str,
        account_field: str,
        permission_set_field: str,
    ):
        credentials = service_account.Credentials.from_service_account_info(
            credentials_info,
            scopes=SCOPES,
            subject=subject,
        )
        self._session = AuthorizedSession(credentials)
        self._customer_id = customer_id
        self._schema_name = schema_name
        self._account_field = account_field
        self._permission_set_field = permission_set_field

    def resolve_assignment(self, group_name: str) -> Optional[Dict[str, str]]:
        """Return {"account_id": "...", "permission_set_arn": "..."} when metadata is set."""
        params = {
            "customer": self._customer_id,
            "maxResults": 2,
            "query": f"name='{group_name}'",
            "customFieldMask": self._schema_name,
        }
        response = self._session.get(GROUPS_ENDPOINT, params=params, timeout=10)
        if response.status_code != 200:
            LOGGER.error("Google Directory API error %s: %s", response.status_code, response.text)
            return None

        payload = response.json()
        groups = payload.get("groups", [])
        if not groups:
            LOGGER.info("No Google group metadata found for %s", group_name)
            return None

        schema_fields = (
            groups[0]
            .get("customFields", {})
            .get(self._schema_name, {})
        )
        account_id = self._extract_field(schema_fields, self._account_field)
        permission_set_arn = self._extract_field(schema_fields, self._permission_set_field)
        if not account_id or not permission_set_arn:
            LOGGER.info(
                "Schema %s incomplete for %s (account_id=%s, permission_set=%s)",
                self._schema_name,
                group_name,
                bool(account_id),
                bool(permission_set_arn),
            )
            return None
        return {"account_id": account_id, "permission_set_arn": permission_set_arn}

    @staticmethod
    def _extract_field(schema_fields: Dict[str, Dict[str, str]], field: str) -> Optional[str]:
        raw_value = schema_fields.get(field)
        if isinstance(raw_value, dict):
            return raw_value.get("value")
        return raw_value
