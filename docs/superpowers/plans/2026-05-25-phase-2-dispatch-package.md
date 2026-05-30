# Phase 2 Dispatch Package — subagent prompts + execution order

> Companion to `2026-05-25-phase-2-cloud-connectors-plan.md`. This file is the operator's runbook for actually launching the parallel work. Each subagent prompt is self-contained: an agent reading it from a cold start should be able to complete the task without further context, modulo the plan and the repo itself.

---

## Execution order

```
┌─ Phase 2a (sequential, on main) ─────────────────────────────────┐
│  Step 0. User runs scripts/cleanup-crlf-and-cache.ps1            │
│  Step 0. User runs scripts/audit-env.ps1                         │
│  Step 1. Cowork: implement Task 2a-1 (watermark CRUD)            │
│  Step 2. Cowork: implement Task 2a-2 (ComposioClient)            │
│  Step 3. User pushes 2a commits to origin/main                   │
└──────────────────────────────────────────────────────────────────┘
                                │
                                ▼
┌─ Phase 2b (parallel, 4 worktrees) ───────────────────────────────┐
│  Step 4. User runs scripts/setup-worktrees.ps1                   │
│  Step 5. Cowork dispatches 4 subagents IN A SINGLE MESSAGE       │
│          (Anthropic harness best practice: parallel Agent calls) │
│            ├── Agent A → trees/connector-gdrive                  │
│            ├── Agent B → trees/connector-onedrive                │
│            ├── Agent C → trees/connector-gmail                   │
│            └── Agent D → trees/connector-outlook                 │
│  Step 6. Each agent writes RESULTS.md and commits on its branch  │
└──────────────────────────────────────────────────────────────────┘
                                │
                                ▼
┌─ Phase 2c (sequential, on main) ─────────────────────────────────┐
│  Step 7. User reviews 4 RESULTS.md files                         │
│  Step 8. User merges/cherry-picks each connector branch          │
│  Step 9. Cowork: implement Task 2c-7 (CLI wiring)                │
│  Step 10. User provides Composio creds; integration test (Task   │
│           2c-8) runs against at least one real account           │
│  Step 11. Cowork: implement Task 2c-9 (docs refresh)             │
│  Step 12. User pushes final commits; Phase 2 done                │
└──────────────────────────────────────────────────────────────────┘
```

---

## Subagent prompts (Phase 2b)

Each prompt is intentionally self-contained. The shared preamble appears in every prompt. The connector-specific section follows.

### Shared preamble (paste into every Agent prompt)

```
You are implementing one cloud connector for the super-rag pipeline. You are working IN ISOLATION inside a git worktree — do NOT touch files outside it. Another agent is doing each of the other three connectors in parallel.

REPO ROOT (your worktree): C:\Users\jswil\repos\super-rag-gdrive-onedrive\trees\connector-<VENDOR>
ASSIGNED BRANCH: feat/connector-<VENDOR>

REQUIRED READING (read these in order before writing any code):
1. docs/superpowers/plans/2026-05-25-phase-2-cloud-connectors-plan.md  — the full plan; pay special attention to YOUR task section
2. src/rag/connectors/__init__.py  — the Connector Protocol contract you must satisfy
3. src/rag/types.py  — ChangeEvent and RawDoc data shapes
4. src/rag/composio_client.py  — the shared Composio wrapper (Task 2a-2, already on main)
5. src/rag/metadata.py  — MetadataStore with get_watermark / set_watermark (Task 2a-1, already on main)
6. src/rag/connectors/localfs.py  — the reference implementation; mirror its style

DISCIPLINE:
- TDD only. Write the failing test first. Then implement. Then green. No exceptions.
- Use respx or unittest.mock to mock ComposioClient; do NOT call real APIs from unit tests.
- Capture realistic-looking fixture JSON in tests/fixtures/cloud/<vendor>_*.json. If you don't have a real response sample, construct one that matches the documented API schema (cite the source URL in a comment).
- Run after every meaningful change:
    pytest tests/unit/test_<VENDOR>.py -x
    ruff check src/rag/connectors/<VENDOR>.py tests/unit/test_<VENDOR>.py
    ruff format src/rag/connectors/<VENDOR>.py tests/unit/test_<VENDOR>.py
- DO NOT modify ANY file outside your assigned scope. If you find a bug in shared code (composio_client.py, metadata.py, Connector Protocol), document it in RESULTS.md "Open questions for reviewer" — do NOT fix it (another agent might be hitting the same code path).
- DO NOT install new packages; the dependencies in pyproject.toml are fixed for this task.
- DO NOT run integration tests (-m integration). Those are deferred to Task 2c-8 on main.

DELIVERABLES (commit on your branch, in this order):
1. tests/unit/test_<VENDOR>.py (red first commit acceptable, then green)
2. src/rag/connectors/<VENDOR>.py
3. tests/fixtures/cloud/<vendor>_*.json
4. RESULTS.md at the worktree root (use the template in the plan)

WHEN DONE:
- All unit tests green: pytest tests/unit/test_<VENDOR>.py
- Ruff clean
- RESULTS.md written
- All commits pushed to feat/connector-<VENDOR>
- Final message back to orchestrator: one-paragraph summary + path to RESULTS.md

STOP CONDITIONS:
- If you encounter a contradiction in the plan, write a note in RESULTS.md "Open questions for reviewer" and pick the most defensible interpretation. Do NOT block the orchestrator.
- If a unit test you wrote cannot be made to pass without an architectural change, STOP and document the issue in RESULTS.md. Do not invent workarounds.
```

### Agent A — Google Drive

```
<SHARED PREAMBLE>

YOUR TASK: Task 2b-3 in the plan (Google Drive connector).
WORKTREE: trees/connector-gdrive
BRANCH:   feat/connector-gdrive
KEY FILE: src/rag/connectors/gdrive.py

Composio actions you'll use:
  - GOOGLEDRIVE_GET_CHANGES_START_PAGE_TOKEN
  - GOOGLEDRIVE_LIST_CHANGES         (uses pageToken; returns changes[], nextPageToken, newStartPageToken)
  - GOOGLEDRIVE_GET_FILE_METADATA
  - GOOGLEDRIVE_DOWNLOAD_FILE        (for binary files)
  - GOOGLEDRIVE_EXPORT_FILE          (for Google-native: Docs → DOCX, Sheets → CSV, Slides → PDF)

Watermark = the Drive `pageToken` (start) → `newStartPageToken` (after consuming a delta).
First-run policy: get start page token, persist it, yield nothing. (User does an explicit re-seed if they want backfill.)

Edge cases the test suite MUST cover:
  - Added file → ChangeEvent(operation="upsert")
  - Modified file → ChangeEvent(operation="upsert")  (same shape as added)
  - Trashed file → ChangeEvent(operation="delete")
  - Google-native Doc → fetch_content exports as DOCX
  - PDF → fetch_content downloads directly
  - Pagination (nextPageToken loop)
  - Auth failure → ConnectorAuthError propagates
  - Rate limit → ConnectorRateLimitError propagates

Reference docs (read for field names):
  - https://developers.google.com/drive/api/v3/reference/changes/list
  - https://developers.google.com/drive/api/v3/reference/files/get
  - https://developers.google.com/drive/api/v3/reference/files/export
```

### Agent B — OneDrive

```
<SHARED PREAMBLE>

YOUR TASK: Task 2b-4 in the plan (OneDrive connector).
WORKTREE: trees/connector-onedrive
BRANCH:   feat/connector-onedrive
KEY FILE: src/rag/connectors/onedrive.py

Composio actions you'll use:
  - MICROSOFT_ONEDRIVE_DELTA_LIST      (GET /me/drive/root/delta)
  - MICROSOFT_ONEDRIVE_GET_ITEM_METADATA
  - MICROSOFT_ONEDRIVE_DOWNLOAD_ITEM

Watermark = the @odata.deltaLink token returned at the END of a paginated delta walk. First-run: call without token=, walk all pages, persist final deltaLink, yield ChangeEvents for any items found. (Unlike Drive, OneDrive's delta IS the initial backfill.)

Edge cases the test suite MUST cover:
  - New item → ChangeEvent(operation="upsert")
  - Modified item → ChangeEvent(operation="upsert")
  - Deleted item (item has "deleted": {"state": "deleted"}) → ChangeEvent(operation="delete")
  - Folder items skipped (only files yielded)
  - Pagination via @odata.nextLink
  - Final page's @odata.deltaLink is persisted as the watermark
  - Auth failure → ConnectorAuthError
  - Rate limit → ConnectorRateLimitError

Reference docs:
  - https://learn.microsoft.com/en-us/graph/api/driveitem-delta
  - https://learn.microsoft.com/en-us/graph/api/driveitem-get
  - https://learn.microsoft.com/en-us/graph/api/driveitem-get-content
```

### Agent C — Gmail

```
<SHARED PREAMBLE>

YOUR TASK: Task 2b-5 in the plan (Gmail connector).
WORKTREE: trees/connector-gmail
BRANCH:   feat/connector-gmail
KEY FILE: src/rag/connectors/gmail.py

Composio actions you'll use:
  - GMAIL_GET_PROFILE        (returns historyId — initial watermark)
  - GMAIL_LIST_HISTORY       (startHistoryId; returns messagesAdded, messagesDeleted, etc.)
  - GMAIL_GET_MESSAGE
  - GMAIL_GET_ATTACHMENT

Watermark = Gmail's historyId (a monotonically increasing integer per account).
First-run: GMAIL_GET_PROFILE → persist historyId → yield nothing.

CRITICAL — attachment_only mode (config default = True):
  - One ChangeEvent per ATTACHMENT, not per message.
  - doc_id = f"{messageId}:{attachmentId}"
  - Skip inline images (Content-Disposition: inline AND content-id present)
  - Only include attachments whose filename has a useful extension (.pdf, .docx, .txt, .md, …)
When attachment_only=False:
  - One ChangeEvent per message
  - doc_id = messageId
  - fetch_content returns text/plain body (or text/html → strip)

Edge cases the test suite MUST cover:
  - First-run seed (no historyId stored)
  - History pagination
  - messagesAdded → upsert (one event per attachment in attachment-only mode)
  - messagesDeleted → delete
  - Base64url decoding of attachment payload (Gmail encodes as urlsafe base64)
  - Skipping inline images
  - Auth failure → ConnectorAuthError
  - Rate limit → ConnectorRateLimitError

Reference docs:
  - https://developers.google.com/gmail/api/reference/rest/v1/users.history/list
  - https://developers.google.com/gmail/api/reference/rest/v1/users.messages/get
  - https://developers.google.com/gmail/api/reference/rest/v1/users.messages.attachments/get
```

### Agent D — Outlook

```
<SHARED PREAMBLE>

YOUR TASK: Task 2b-6 in the plan (Outlook connector).
WORKTREE: trees/connector-outlook
BRANCH:   feat/connector-outlook
KEY FILE: src/rag/connectors/outlook.py

Composio actions you'll use:
  - MICROSOFT_OUTLOOK_LIST_MESSAGES_DELTA   (GET /me/messages/delta)
  - MICROSOFT_OUTLOOK_GET_MESSAGE
  - MICROSOFT_OUTLOOK_LIST_ATTACHMENTS
  - MICROSOFT_OUTLOOK_GET_ATTACHMENT

Watermark = the @odata.deltaLink token (same general pattern as OneDrive).
First-run policy: same as OneDrive — walk full delta, yield events, persist final deltaLink.

CRITICAL — attachment_only mode (config default = True):
  - Same semantics as Gmail (one event per attachment, doc_id = "{messageId}:{attachmentId}").
  - Outlook attachments come back base64-encoded in `contentBytes` (NOT base64url — plain base64).
  - Filter on attachment "@odata.type == #microsoft.graph.fileAttachment"; skip itemAttachments (other Outlook items) and referenceAttachments (cloud-file links).

Edge cases the test suite MUST cover:
  - First-run delta with no token
  - Delta with stored deltaLink
  - "@removed": {"reason": "removed"} → ChangeEvent(operation="delete")
  - One event per attachment (when attachment_only=True)
  - Plain base64 (not base64url) decoding
  - Auth failure → ConnectorAuthError
  - Rate limit → ConnectorRateLimitError

Reference docs:
  - https://learn.microsoft.com/en-us/graph/api/message-delta
  - https://learn.microsoft.com/en-us/graph/api/message-list-attachments
  - https://learn.microsoft.com/en-us/graph/api/attachment-get
```

---

## Cherry-pick / merge strategy (Phase 2c kickoff)

When all four `RESULTS.md` files exist and all four branches have green unit tests, the operator merges in any order. Each connector lives in its own file under `src/rag/connectors/`, so there's no merge conflict surface across them. The ONLY shared touch-point is `src/rag/serve/cli.py` — and that's edited by Task 2c-7 on main, AFTER the four worktrees merge.

Suggested merge order:

```bash
git checkout main
git merge --no-ff feat/connector-gdrive   -m "[GDRIVE] Task 2b-3: merge connector worktree"
git merge --no-ff feat/connector-onedrive -m "[ONEDRIVE] Task 2b-4: merge connector worktree"
git merge --no-ff feat/connector-gmail    -m "[GMAIL] Task 2b-5: merge connector worktree"
git merge --no-ff feat/connector-outlook  -m "[OUTLOOK] Task 2b-6: merge connector worktree"
pytest                                     # full unit suite must stay green
```

After Phase 2c completes, clean up:

```bash
git worktree remove trees/connector-gdrive
git worktree remove trees/connector-onedrive
git worktree remove trees/connector-gmail
git worktree remove trees/connector-outlook
git worktree prune
git branch -d feat/connector-gdrive feat/connector-onedrive feat/connector-gmail feat/connector-outlook
```
