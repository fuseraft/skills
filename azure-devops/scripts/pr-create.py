#!/usr/bin/env python3
"""Create an Azure DevOps pull request via REST.

Opens a pull request from --source-branch into --target-branch (default main).
Branch names may be short ("feature/x") or full ("refs/heads/feature/x"). The
description is Markdown, which is what Azure DevOps renders for pull requests,
so it is sent as written. Azure DevOps rejects a second active pull request for
the same source and target pair; that message is reported as the error. Branch
policies and required reviewers configured on the server still apply.
"""

from __future__ import annotations

import argparse
import sys
from typing import Any, Dict, List, Optional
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

MAX_DESCRIPTION = 4000


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(description="Create an Azure DevOps pull request")
    add_common_arguments(parser, include_repo=True)
    parser.add_argument("--title", required=True, help="Pull request title")
    parser.add_argument(
        "--source-branch",
        required=True,
        help="Branch holding the changes; it must already be pushed to the remote",
    )
    parser.add_argument(
        "--target-branch", default="main", help="Branch to merge into (default: main)"
    )
    parser.add_argument(
        "--description",
        help=f"Markdown description (Azure DevOps allows at most {MAX_DESCRIPTION} characters)",
    )
    parser.add_argument(
        "--draft", action="store_true", help="Create the pull request as a draft"
    )
    parser.add_argument(
        "--work-item-id",
        action="append",
        help="Work item ID to link; repeat the flag or pass a comma-separated list",
    )
    parser.add_argument(
        "--reviewer-id",
        action="append",
        help="Reviewer identity GUID; repeat the flag or pass a comma-separated list",
    )
    return parser


def to_ref_name(name: str) -> str:
    trimmed = name.strip()
    if trimmed.startswith("refs/"):
        return trimmed
    return f"refs/heads/{trimmed}"


def split_list(values: Optional[List[str]]) -> List[str]:
    result: List[str] = []
    for value in values or []:
        result.extend(part.strip() for part in value.split(",") if part.strip())
    return result


def build_web_url(context: Dict[str, Any], repo: str, pr_id: Any) -> Optional[str]:
    org = context.get("org")
    project = context.get("project")
    if not (org and project and pr_id):
        return None
    return (
        f"{org.rstrip('/')}/{quote(project, safe='')}/_git/"
        f"{quote(repo, safe='')}/pullrequest/{pr_id}"
    )


def main() -> int:
    parser = build_parser()
    args = parser.parse_args()

    try:
        if not args.title.strip():
            raise AdoScriptError("--title cannot be empty")
        if not args.source_branch.strip():
            raise AdoScriptError("--source-branch cannot be empty")
        if not args.target_branch.strip():
            raise AdoScriptError("--target-branch cannot be empty")

        source_ref = to_ref_name(args.source_branch)
        target_ref = to_ref_name(args.target_branch)
        if source_ref == target_ref:
            raise AdoScriptError(
                "Source and target branch are the same; there is nothing to merge"
            )

        if args.description and len(args.description) > MAX_DESCRIPTION:
            raise AdoScriptError(
                f"Description is {len(args.description)} characters; "
                f"Azure DevOps allows at most {MAX_DESCRIPTION}"
            )

        work_items = split_list(args.work_item_id)
        for item in work_items:
            if not item.isdigit():
                raise AdoScriptError(f"Work item ID '{item}' is not a number")
        reviewers = split_list(args.reviewer_id)

        context = resolve_context(args, include_repo=True)
        repo = require_context_value(context, "repo", "repository name")
        availability = determine_backend_availability(context)
        backend = resolve_backend(args.backend, availability)
        if backend != "rest":
            raise AdoScriptError(
                "pr-create.py currently supports only the REST backend"
            )

        request_body: Dict[str, Any] = {
            "sourceRefName": source_ref,
            "targetRefName": target_ref,
            "title": args.title,
            "isDraft": bool(args.draft),
        }
        if args.description:
            request_body["description"] = args.description
        if work_items:
            request_body["workItemRefs"] = [{"id": item} for item in work_items]
        if reviewers:
            request_body["reviewers"] = [{"id": item} for item in reviewers]

        response = ado_rest_request(
            context,
            method="POST",
            path=f"_apis/git/repositories/{quote(repo, safe='')}/pullrequests",
            project=context.get("project"),
            body=request_body,
        )

        pull_request = response["data"] or {}
        new_id = pull_request.get("pullRequestId")
        payload: Dict[str, Any] = {
            "operation": "pr-create",
            "backend": backend,
            "context": build_context_payload(
                context,
                availability=availability,
                requested_backend=backend,
                include_repo=True,
                verbose=args.verbose,
            ),
            "request": {"repo": repo, "pull_request": request_body},
            "result": {
                "pull_request_id": new_id,
                "title": pull_request.get("title"),
                "status": pull_request.get("status"),
                "is_draft": pull_request.get("isDraft"),
                "merge_status": pull_request.get("mergeStatus"),
                "source_branch": pull_request.get("sourceRefName"),
                "target_branch": pull_request.get("targetRefName"),
                "created_by": (pull_request.get("createdBy") or {}).get("displayName"),
                "web_url": build_web_url(context, repo, new_id),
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
