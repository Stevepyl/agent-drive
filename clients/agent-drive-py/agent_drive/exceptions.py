"""Agent Drive SDK exceptions."""

from __future__ import annotations


class AgentDriveError(Exception):
    """Base exception for Agent Drive SDK errors."""

    def __init__(self, message: str, response: object | None = None):
        super().__init__(message)
        self.response = response


class StatusError(AgentDriveError):
    """Preserves the HTTP status code for API errors."""

    def __init__(
        self,
        message: str,
        status_code: int,
        response: object | None = None,
    ):
        super().__init__(message, response)
        self.status_code = status_code


class ConflictError(StatusError):
    """HTTP 409 write conflict."""

    def __init__(
        self,
        message: str,
        status_code: int = 409,
        response: object | None = None,
        server_revision: int | None = None,
    ):
        super().__init__(message, status_code, response)
        self.server_revision = server_revision
