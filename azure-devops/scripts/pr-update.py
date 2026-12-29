#!/usr/bin/env python3
"""Update an Azure DevOps pull request via REST.

Sends a PATCH containing only the fields you pass, so everything else on the
pull request is left alone. At least one change is required. --description
replaces the whole description (it is not appended to); pass an empty string to
clear it. The description is Markdown, sent as written, and Azure DevOps limits
it to 4000 characters. To merge a pull request use pr-complete; this script
cannot complete one. Linked work items and reviewers are not changed here.
"""

from __future__ import annotations

import argparse
import sys
from typing import Any, Dict, Optional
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
    parser = argparse.ArgumentParser(description="Update an Azure DevOps pull request")
    add_common_arguments(parser, include_repo=True)
    parser.add_argument("--id", required=True, type=int, help="Pull request ID")
    parser.add_argument("--title", help="New title")
    parser.add_argument(
        "--description",
        help=(
            "New Markdown description; replaces the existing one "
            f"(at most {MAX_DESCRIPTION} characters)"
        ),
    )
    parser.add_argument(
        "--target-branch",
        help='New target branch, short ("main") or full ("refs/heads/main")',
    )
    parser.add_argument(
        "--draft", action="store_true", help="Turn the pull request into a draft"
    )
    parser.add_argument(
        "--publish",
        action="store_true",
        help="Take the pull request out of draft",
    )
    parser.add_argument(
        "--status",
        choices=("active", "abandoned"),
        help="abandoned abandons the pull request; active reactivates an abandoned one",
    )
    return parser


def build_web_url(context: Dict[str, Any], repo: str, pr_id: int) -> Optional[str]:
    org = context.get("org")
    project = context.get("project")
    if not (org and project):
        return None
    return (
        f"{org.rstrip('/')}/{quote(project, safe='')}/_git/"
        f"{quote(repo, safe='')}/pullrequest/{pr_id}"
    )


def main() -> int:
    parser = build_parser()
    args = parser.parse_args()

    try:
        if not (
            args.title is not None
            or args.description is not None
            or args.target_branch is not None
            or args.status is not None
            or args.draft
            or args.publish
        ):
            raise AdoScriptError(
                "Nothing to update; pass at least one of --title, --description, "
                "--target-branch, --draft, --publish, --status"
            )
        if args.draft and args.publish:
            raise AdoScriptError("--draft and --publish cannot be used together")
        if args.title is not None and not args.title.strip():
            raise AdoScriptError("--title cannot be empty")
        if args.description is not None and len(args.description) > MAX_DESCRIPTION:
            raise AdoScriptError(
                f"Description is {len(args.description)} characters; "
                f"Azure DevOps allows at most {MAX_DESCRIPTION}"
            )
        if args.target_branch is not None and not args.target_branch.strip():
            raise AdoScriptError("--target-branch cannot be empty")

        context = resolve_context(args, include_repo=True)
        repo = require_context_value(context, "repo", "repository name")
        availability = determine_backend_availability(context)
        backend = resolve_backend(args.backend, availability)
        if backend != "rest":
            raise AdoScriptError(
                "pr-update.py currently supports only the REST backend"
            )

        request_body: Dict[str, Any] = {}
        if args.title is not None:
            request_body["title"] = args.title
        if args.description is not None:
            request_body["description"] = args.description
        if args.target_branch is not None:
            target = args.target_branch.strip()
            if not target.startswith("refs/"):
                target = f"refs/heads/{target}"
            request_body["targetRefName"] = target
        if args.draft:
            request_body["isDraft"] = True
        if args.publish:
            request_body["isDraft"] = False
        if args.status is not None:
            request_body["status"] = args.status

        response = ado_rest_request(
            context,
            method="PATCH",
            path=f"_apis/git/repositories/{quote(repo, safe='')}/pullRequests/{args.id}",
            project=context.get("project"),
            body=request_body,
        )

        pull_request = response["data"] or {}
        payload: Dict[str, Any] = {
            "operation": "pr-update",
            "backend": backend,
            "context": build_context_payload(
                context,
                availability=availability,
                requested_backend=backend,
                include_repo=True,
                verbose=args.verbose,
            ),
            "request": {"repo": repo, "id": args.id, "changes": request_body},
            "result": {
                "pull_request_id": pull_request.get("pullRequestId", args.id),
                "title": pull_request.get("title"),
                "description": pull_request.get("description"),
                "status": pull_request.get("status"),
                "is_draft": pull_request.get("isDraft"),
                "merge_status": pull_request.get("mergeStatus"),
                "source_branch": pull_request.get("sourceRefName"),
                "target_branch": pull_request.get("targetRefName"),
                "web_url": build_web_url(context, repo, args.id),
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
