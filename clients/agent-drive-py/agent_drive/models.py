"""Data models for the Agent Drive SDK."""

from __future__ import annotations

from dataclasses import dataclass
from datetime import datetime


@dataclass
class FileInfo:
    """Represents a file entry from a directory listing."""

    name: str
    size: int
    is_dir: bool
    mtime: int | None = None  # Unix seconds, 0/None means unknown


@dataclass
class StatResult:
    """Represents file metadata from HEAD."""

    size: int
    is_dir: bool
    revision: int
    mtime: datetime | None = None


@dataclass
class SearchResult:
    """Represents a search result."""

    path: str
    name: str
    size_bytes: int
    score: float | None = None


@dataclass
class PartURL:
    """A presigned URL for uploading one part."""

    number: int
    url: str
    size: int
    checksum_sha256: str | None = None
    checksum_crc32c: str | None = None
    headers: dict | None = None
    expires_at: str | None = None


@dataclass
class UploadPlan:
    """The server's 202 response for large file uploads."""

    upload_id: str
    part_size: int
    parts: list[PartURL]


@dataclass
class PatchPartURL:
    """Describes one dirty part the client must upload."""

    number: int
    url: str
    size: int
    headers: dict | None = None
    expires_at: str | None = None
    read_url: str | None = None
    read_headers: dict | None = None


@dataclass
class PatchPlan:
    """The server's response for a PATCH request."""

    upload_id: str
    part_size: int
    upload_parts: list[PatchPartURL]
    copied_parts: list[int]


@dataclass
class UploadMeta:
    """The server's response for querying active uploads."""

    upload_id: str
    parts_total: int
    status: str
    expires_at: str


@dataclass
class VaultSecret:
    """Secret metadata returned by the management API."""

    name: str
    secret_type: str
    revision: int
    created_by: str
    created_at: datetime
    updated_at: datetime


@dataclass
class VaultTokenIssueResponse:
    """Response when issuing a scoped capability token."""

    token: str
    token_id: str
    expires_at: datetime


@dataclass
class VaultAuditEvent:
    """Audit event returned by the vault audit API."""

    event_id: str
    event_type: str
    timestamp: datetime
    token_id: str | None = None
    agent_id: str | None = None
    task_id: str | None = None
    secret_name: str | None = None
    field_name: str | None = None
    adapter: str | None = None
    detail: dict | None = None
