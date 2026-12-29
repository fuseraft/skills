#!/usr/bin/env python3
"""Cast a review vote on an Azure DevOps pull request via REST.

Votes as the identity that owns the PAT (looked up through connectionData),
unless --reviewer-id is given. This records a review decision under that
person's name, so only run it when that person has actually decided. Branch
policies are not affected; the vote only counts toward them.
"""

from __future__ import annotations

import argparse
import sys
from typing import Any, Dict
from urllib.parse import quote

from _ado_common import (
    AdoScriptError,
    add_common_arguments,
    ado_rest_request,
    build_context_payload,
    determine_backend_availability,
    emit_output,
    require_context_value,
    resolve_backend,
    resolve_context,
)

VOTE_VALUES = {
    "approve": 10,
    "approveWithSuggestions": 5,
    "reset": 0,
    "waitForAuthor": -5,
    "reject": -10,
}


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        description="Cast a review vote on an Azure DevOps pull request"
    )
    add_common_arguments(parser, include_repo=True)
    parser.add_argument("--id", required=True, type=int, help="Pull request ID")
    parser.add_argument(
        "--vote",
        choices=tuple(VOTE_VALUES),
        default="approve",
        help="Vote to cast (default: approve). 'reset' clears your vote.",
    )
    parser.add_argument(
        "--reviewer-id",
        help="Identity ID to vote as (default: the identity that owns the PAT)",
    )
    return parser


def resolve_reviewer_id(context: Dict[str, Any], explicit: str | None) -> str:
    if explicit:
        return explicit
    # connectionData is organization-level and is only served under a preview api-version.
    connection = ado_rest_request(
        context,
        method="GET",
        path="_apis/connectionData",
        api_version="7.0-preview",
    )["data"] or {}
    reviewer = (connection.get("authenticatedUser") or {}).get("id")
    if not reviewer:
        raise AdoScriptError(
            "Could not determine the identity that owns the PAT; pass --reviewer-id"
        )
    return reviewer


def main() -> int:
    parser = build_parser()
    args = parser.parse_args()

    try:
        context = resolve_context(args, include_repo=True)
        repo = require_context_value(context, "repo", "repository name")
        availability = determine_backend_availability(context)
        backend = resolve_backend(args.backend, availability)
        if backend != "rest":
            raise AdoScriptError("pr-vote.py currently supports only the REST backend")

        reviewer_id = resolve_reviewer_id(context, args.reviewer_id)
        vote_value = VOTE_VALUES[args.vote]
        path = (
            f"_apis/git/repositories/{quote(repo, safe='')}/pullRequests/{args.id}"
            f"/reviewers/{quote(reviewer_id, safe='')}"
        )
        response = ado_rest_request(
            context,
            method="PUT",
            path=path,
            project=context.get("project"),
            body={"vote": vote_value},
        )

        data = response["data"] or {}
        payload: Dict[str, Any] = {
            "operation": "pr-vote",
            "backend": backend,
            "context": build_context_payload(
                context,
                availability=determine_backend_availability(context),
                requested_backend=backend,
                include_repo=True,
                verbose=args.verbose,
            ),
            "request": {
                "repo": repo,
                "id": args.id,
                "reviewer_id": reviewer_id,
                "vote": args.vote,
                "vote_value": vote_value,
            },
            "result": {
                "reviewer": data.get("displayName"),
                "reviewer_id": data.get("id"),
                "unique_name": data.get("uniqueName"),
                "vote": data.get("vote"),
                "is_required": data.get("isRequired"),
                "has_declined": data.get("hasDeclined"),
            },
        }
        if args.verbose:
            payload["rest"] = {
                "status_code": response["status_code"],
                "url": response["url"],
            }
        emit_output(payload, args.output)
        return 0
    except AdoScriptError as exc:
        emit_output({"error": str(exc)}, args.output)
        return 1


if __name__ == "__main__":
    sys.exit(main())
