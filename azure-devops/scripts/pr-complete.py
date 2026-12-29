#!/usr/bin/env python3
"""Complete (merge) an Azure DevOps pull request via REST.

Reads the pull request, then sends a completion request for its current source
commit so the merge fails instead of picking up commits pushed after you looked.
Branch policies are always enforced; there is no bypass option. The source
branch is kept unless --delete-source-branch is given, because a release branch
is often the source of more than one pull request.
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

MERGE_STRATEGIES = ("noFastForward", "squash", "rebase", "rebaseMerge")


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        description="Complete (merge) an Azure DevOps pull request"
    )
    add_common_arguments(parser, include_repo=True)
    parser.add_argument("--id", required=True, type=int, help="Pull request ID")
    parser.add_argument(
        "--merge-strategy",
        choices=MERGE_STRATEGIES,
        default="noFastForward",
        help="Merge strategy (default: noFastForward, a real merge commit)",
    )
    parser.add_argument(
        "--merge-commit-message",
        help="Merge commit message (default: the message already on the pull request)",
    )
    parser.add_argument(
        "--delete-source-branch",
        action="store_true",
        help="Delete the source branch after the merge (default: keep it)",
    )
    parser.add_argument(
        "--transition-work-items",
        action="store_true",
        help="Move linked work items to their completed state (default: leave them)",
    )
    return parser


def build_pr_path(repo: str, pr_id: int) -> str:
    encoded_repo = quote(repo, safe="")
    return f"_apis/git/repositories/{encoded_repo}/pullRequests/{pr_id}"


def build_payload(
    *,
    context: Dict[str, str | None],
    backend: str,
    response: Dict[str, Any],
    repo: str,
    pr_id: int,
    source_commit: str,
    completion_options: Dict[str, Any],
    verbose: bool,
) -> Dict[str, Any]:
    pull_request = response["data"] or {}
    payload: Dict[str, Any] = {
        "operation": "pr-complete",
        "backend": backend,
        "context": build_context_payload(
            context,
            availability=determine_backend_availability(context),
            requested_backend=backend,
            include_repo=True,
            verbose=verbose,
        ),
        "request": {
            "repo": repo,
            "id": pr_id,
            "source_commit": source_commit,
            "completion_options": completion_options,
        },
        "result": {
            "pull_request_id": pull_request.get("pullRequestId", pr_id),
            "title": pull_request.get("title"),
            "status": pull_request.get("status"),
            "merge_status": pull_request.get("mergeStatus"),
            "source_branch": pull_request.get("sourceRefName"),
            "target_branch": pull_request.get("targetRefName"),
            "closed_date": pull_request.get("closedDate"),
            "merge_commit": (pull_request.get("lastMergeCommit") or {}).get("commitId"),
            "auto_complete": (pull_request.get("autoCompleteSetBy") or {}).get(
                "displayName"
            ),
        },
    }
    if verbose:
        payload["rest"] = {
            "status_code": response["status_code"],
            "url": response["url"],
        }
    return payload


def main() -> int:
    parser = build_parser()
    args = parser.parse_args()

    try:
        context = resolve_context(args, include_repo=True)
        repo = require_context_value(context, "repo", "repository name")
        availability = determine_backend_availability(context)
        backend = resolve_backend(args.backend, availability)
        if backend != "rest":
            raise AdoScriptError(
                "pr-complete.py currently supports only the REST backend"
            )

        pr_path = build_pr_path(repo, args.id)
        project = context.get("project")
        current = (
            ado_rest_request(context, method="GET", path=pr_path, project=project)[
                "data"
            ]
            or {}
        )

        status = current.get("status")
        if status != "active":
            raise AdoScriptError(
                f"Pull request {args.id} is {status}, not active; nothing to complete"
            )
        if current.get("isDraft"):
            raise AdoScriptError(f"Pull request {args.id} is a draft")
        merge_status = current.get("mergeStatus")
        if merge_status != "succeeded":
            raise AdoScriptError(
                f"Pull request {args.id} merge status is '{merge_status}', not 'succeeded'"
            )

        source_commit = (current.get("lastMergeSourceCommit") or {}).get("commitId")
        if not source_commit:
            raise AdoScriptError(
                "Pull request has no lastMergeSourceCommit to complete against"
            )

        message = args.merge_commit_message or (
            current.get("completionOptions") or {}
        ).get("mergeCommitMessage")

        completion_options: Dict[str, Any] = {
            "mergeStrategy": args.merge_strategy,
            "deleteSourceBranch": args.delete_source_branch,
            "transitionWorkItems": args.transition_work_items,
            "bypassPolicy": False,
        }
        if message:
            completion_options["mergeCommitMessage"] = message

        request_body = {
            "status": "completed",
            "lastMergeSourceCommit": {"commitId": source_commit},
            "completionOptions": completion_options,
        }
        response = ado_rest_request(
            context,
            method="PATCH",
            path=pr_path,
            project=project,
            body=request_body,
        )

        payload = build_payload(
            context=context,
            backend=backend,
            response=response,
            repo=repo,
            pr_id=args.id,
            source_commit=source_commit,
            completion_options=completion_options,
            verbose=args.verbose,
        )
        emit_output(payload, args.output)
        return 0
    except AdoScriptError as exc:
        emit_output({"error": str(exc)}, args.output)
        return 1


if __name__ == "__main__":
    sys.exit(main())
