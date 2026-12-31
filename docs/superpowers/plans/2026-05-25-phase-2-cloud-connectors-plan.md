# Phase 2 — Cloud Connectors Plan (Plan 2 of 4)

> **For agentic workers:** REQUIRED SUB-SKILL: Use `superpowers:test-driven-development` for every per-connector task (Tasks 3–6), and `superpowers:subagent-driven-development` for parallel-worktree execution. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal.** Land four cloud connectors — Google Drive, OneDrive, Gmail, Outlook — each conforming to the existing `Connector` Protocol in `src/rag/connectors/__init__.py`. After Plan 2, `rag sync` ingests changes from any combination of `localfs` + `gdrive` + `onedrive` + `gmail` + `outlook` configured in `config.yaml`, without touching the rest of the pipeline.

**Why Composio.** OAuth flows, token refresh, scope management, and per-vendor API quirks live behind Composio's connected-account model. The repo never stores client secrets and never implements an OAuth dance. Each `account` field in `config.yaml` IS a Composio `connected_account_id`. Per the user's tool-routing rules: native MCP first, Composio for cross-system orchestration — Composio fits here because we're brokering four separate identity providers (Google + Microsoft) with delta-sync semantics that vary per API.

**What does NOT change.** Pipeline downstream of `Connector` is untouched — parser, chunker, embedder, index, metadata, sync orchestrator, query engine, LLM backends, CLI. The `Connector` Protocol, the `ChangeEvent`/`RawDoc` dataclasses, and the chunk-id convention (`{source}:{account}:{doc_id}:{idx:05d}`) are stable contracts.

**Tech additions:**
- `composio-core>=0.5` — Python SDK for the broker
- (Optional, for parser) `extract-msg>=0.50` — `.msg` Outlook attachments
- No new vector-store, LLM, or storage dependencies

**Prerequisites (one-time, NOT in plan tasks):**
- Composio API key in env: `COMPOSIO_API_KEY=...` (user creates at composio.dev → Settings → API Keys)
- Connected accounts created in Composio for each cloud you'll sync:
  - `GOOGLEDRIVE` connection → returns a `connected_account_id`
  - `ONEDRIVE` connection → returns a `connected_account_id`
  - `GMAIL` connection → returns a `connected_account_id`
  - `OUTLOOK` connection → returns a `connected_account_id`
- `config.yaml` updated to reference those IDs as `accounts:` lists
- `scripts/cleanup-crlf-and-cache.ps1` has been run (Plan 2 must start from a clean tree)

---

## Architecture refresher

```
config.yaml         ─┐
                     ├─▶  SyncOrchestrator  ──▶  parser → chunker → embedder → index + metadata
Connector Protocol  ─┘            ▲                                    │
                                  │                                    ▼
       ┌──────────────────────────┴──────────────────────────┐    DeadLetterQueue
       │ localfs.py (Plan 1)                                  │
       │ gdrive.py    (Plan 2, this plan, worktree A)         │
       │ onedrive.py  (Plan 2, this plan, worktree B)         │
       │ gmail.py     (Plan 2, this plan, worktree C)         │
       │ outlook.py   (Plan 2, this plan, worktree D)         │
       └──────────────────────────────────────────────────────┘
                                  │
                                  ▼
                   ComposioClient (shared, Plan 2 Task 2)
                                  │
                                  ▼
                       composio.dev (OAuth broker)
                                  │
                                  ▼
              [Google APIs]   [Microsoft Graph]   etc.
```

**Sync watermark.** Each cloud API uses delta tokens, not raw timestamps. `MetadataStore` gains a `connector_watermark` table keyed by `(source, account)`. `Connector.list_changes(since)` continues to take a `datetime`, but each connector keeps its real watermark in the DB and uses `since` only as a fallback for first-run / re-seed.

---

## File structure (new + modified)

```
super-rag-gdrive-onedrive/
├── docs/superpowers/plans/
│   └── 2026-05-25-phase-2-cloud-connectors-plan.md   # THIS FILE
├── src/rag/
│   ├── composio_client.py            # NEW — Task 2 — shared Composio wrapper
│   ├── metadata.py                   # MODIFIED — Task 1 — adds watermark CRUD
│   ├── connectors/
│   │   ├── gdrive.py                 # NEW — Task 3 (worktree A)
│   │   ├── onedrive.py               # NEW — Task 4 (worktree B)
│   │   ├── gmail.py                  # NEW — Task 5 (worktree C)
│   │   └── outlook.py                # NEW — Task 6 (worktree D)
│   └── serve/cli.py                  # MODIFIED — Task 7 — wires new connectors
├── tests/unit/
│   ├── test_metadata_watermark.py    # NEW — Task 1
│   ├── test_composio_client.py       # NEW — Task 2
│   ├── test_gdrive.py                # NEW — Task 3 (worktree A)
│   ├── test_onedrive.py              # NEW — Task 4 (worktree B)
│   ├── test_gmail.py                 # NEW — Task 5 (worktree C)
│   └── test_outlook.py               # NEW — Task 6 (worktree D)
├── tests/integration/
│   └── test_e2e_cloud.py             # NEW — Task 8 — gated by -m integration
├── tests/fixtures/cloud/             # NEW — JSON response captures per provider
│   ├── gdrive_changes_list.json
│   ├── gdrive_files_get.json
│   ├── onedrive_delta.json
│   ├── gmail_history.json
│   └── outlook_delta.json
├── config.example.yaml               # MODIFIED — Task 7 — multi-source example
├── pyproject.toml                    # MODIFIED — Task 2 — adds composio-core
├── README.md                         # MODIFIED — Task 9 — Phase 2 status flip
├── docs/ARCHITECTURE.md              # MODIFIED — Task 9 — connector deep-dive
└── docs/CODEMAPS/rag.md              # MODIFIED — Task 9 — new file entries
```

---

## Dispatch shape (parallel worktrees)

- **Phase 2a — sequential on `main`** (Tasks 1 + 2): foundation. Watermark table and shared `ComposioClient`. Both must land + be green before forking.
- **Phase 2b — parallel worktrees** (Tasks 3, 4, 5, 6): one connector per worktree.
  - `feat/connector-gdrive`   ← Task 3, agent A
  - `feat/connector-onedrive` ← Task 4, agent B
  - `feat/connector-gmail`    ← Task 5, agent C
  - `feat/connector-outlook`  ← Task 6, agent D
  - Each worktree branches from the post-Phase-2a tip of `main`.
  - Agents work strictly in their assigned worktree, touch only their connector's files + tests, and produce `RESULTS.md` per the template at the bottom of this doc.
- **Phase 2c — sequential on `main`** (Tasks 7 + 8 + 9): wire, integration test, document. Each worktree is reviewed → cherry-picked or merged → CLI is wired up → integration test runs against real Composio.

---

## Task 1 — Watermark CRUD on MetadataStore

**Files:**
- Modify: `src/rag/metadata.py`
- Create: `tests/unit/test_metadata_watermark.py`

- [ ] **Step 1: Write failing tests** (`tests/unit/test_metadata_watermark.py`)

```python
from __future__ import annotations
from pathlib import Path
from rag.metadata import MetadataStore

def test_get_watermark_returns_none_when_unseen(tmp_path: Path):
    store = MetadataStore(tmp_path / "meta.sqlite")
    assert store.get_watermark("gdrive", "acct_abc") is None

def test_set_then_get_watermark_roundtrip(tmp_path: Path):
    store = MetadataStore(tmp_path / "meta.sqlite")
    store.set_watermark("gdrive", "acct_abc", "page_token_42")
    assert store.get_watermark("gdrive", "acct_abc") == "page_token_42"

def test_watermark_is_per_source_per_account(tmp_path: Path):
    store = MetadataStore(tmp_path / "meta.sqlite")
    store.set_watermark("gdrive", "acct_a", "wa")
    store.set_watermark("gdrive", "acct_b", "wb")
    store.set_watermark("onedrive", "acct_a", "wo")
    assert store.get_watermark("gdrive", "acct_a") == "wa"
    assert store.get_watermark("gdrive", "acct_b") == "wb"
    assert store.get_watermark("onedrive", "acct_a") == "wo"

def test_set_watermark_overwrites(tmp_path: Path):
    store = MetadataStore(tmp_path / "meta.sqlite")
    store.set_watermark("gdrive", "acct_a", "old")
    store.set_watermark("gdrive", "acct_a", "new")
    assert store.get_watermark("gdrive", "acct_a") == "new"
```

Run: `pytest tests/unit/test_metadata_watermark.py -x` → MUST FAIL with `AttributeError` (red).

- [ ] **Step 2: Implement `connector_watermark` table** in `src/rag/metadata.py`

Add inside `MetadataStore.__init__`'s schema bootstrap (alongside the existing tables):

```python
self.db["connector_watermark"].create(
    {
        "source": str,
        "account": str,
        "watermark": str,
        "updated_at": float,
    },
    pk=("source", "account"),
    if_not_exists=True,
)
```

Add the two methods:

```python
def get_watermark(self, source: str, account: str) -> str | None:
    try:
        row = self.db["connector_watermark"].get((source, account))
    except sqlite_utils.db.NotFoundError:
        return None
    return row["watermark"]

def set_watermark(self, source: str, account: str, watermark: str) -> None:
    import time
    self.db["connector_watermark"].upsert(
        {"source": source, "account": account,
         "watermark": watermark, "updated_at": time.time()},
        pk=("source", "account"),
    )
```

- [ ] **Step 3: Tests green**

```bash
pytest tests/unit/test_metadata_watermark.py -x
ruff check src/rag/metadata.py tests/unit/test_metadata_watermark.py
ruff format src/rag/metadata.py tests/unit/test_metadata_watermark.py
```

- [ ] **Step 4: Commit**

```
[META] Task 2a-1: connector_watermark table + CRUD for delta sync
```

---

## Task 2 — Shared `ComposioClient` wrapper

**Files:**
- Create: `src/rag/composio_client.py`
- Create: `tests/unit/test_composio_client.py`
- Modify: `pyproject.toml` (add `composio-core>=0.5`)

**Rationale.** All four connectors call Composio with the same error-handling shape: 401-style → `ConnectorAuthError`, 429 / 5xx → `ConnectorRateLimitError`, anything else surfaces. A thin shared wrapper keeps each connector focused on its API semantics, not on broker error-handling.

- [ ] **Step 1: Update dependencies**

Append to `pyproject.toml` dependencies:

```toml
    "composio-core>=0.5",
```

- [ ] **Step 2: Write failing tests** (`tests/unit/test_composio_client.py`)

```python
from __future__ import annotations
import pytest
from unittest.mock import MagicMock
from rag.composio_client import ComposioClient
from rag.connectors import ConnectorAuthError, ConnectorRateLimitError

def test_execute_passes_action_and_params_through(monkeypatch):
    mock_sdk = MagicMock()
    mock_sdk.actions.execute.return_value = {"data": {"ok": True}}
    client = ComposioClient(sdk=mock_sdk)
    out = client.execute("GOOGLEDRIVE_LIST_FILES", {"pageSize": 10}, "acct_x")
    mock_sdk.actions.execute.assert_called_once_with(
        action="GOOGLEDRIVE_LIST_FILES",
        params={"pageSize": 10},
        connected_account_id="acct_x",
    )
    assert out == {"ok": True}

def test_execute_translates_401_to_auth_error(monkeypatch):
    mock_sdk = MagicMock()
    err = MagicMock(side_effect=Exception("401 unauthorized"))
    mock_sdk.actions.execute.side_effect = err.side_effect
    client = ComposioClient(sdk=mock_sdk)
    with pytest.raises(ConnectorAuthError):
        client.execute("GOOGLEDRIVE_LIST_FILES", {}, "acct_x")

def test_execute_translates_429_to_rate_limit_error(monkeypatch):
    mock_sdk = MagicMock()
    mock_sdk.actions.execute.side_effect = Exception("429 rate limit")
    client = ComposioClient(sdk=mock_sdk)
    with pytest.raises(ConnectorRateLimitError):
        client.execute("GOOGLEDRIVE_LIST_FILES", {}, "acct_x")
```

Run: `pytest tests/unit/test_composio_client.py -x` → red.

- [ ] **Step 3: Implement** (`src/rag/composio_client.py`)

```python
"""Thin wrapper over composio-core: action dispatch + uniform error translation."""
from __future__ import annotations
from typing import Any
from rag.connectors import ConnectorAuthError, ConnectorRateLimitError, ConnectorError


class ComposioClient:
    def __init__(self, *, sdk: Any | None = None, api_key: str | None = None):
        if sdk is None:
            from composio import Composio
            sdk = Composio(api_key=api_key)
        self._sdk = sdk

    def execute(
        self,
        action: str,
        params: dict[str, Any],
        connected_account_id: str,
    ) -> dict[str, Any]:
        try:
            resp = self._sdk.actions.execute(
                action=action,
                params=params,
                connected_account_id=connected_account_id,
            )
        except Exception as exc:
            msg = str(exc).lower()
            if "401" in msg or "unauthorized" in msg or "invalid_grant" in msg:
                raise ConnectorAuthError(str(exc)) from exc
            if "429" in msg or "rate limit" in msg or "quota" in msg:
                raise ConnectorRateLimitError(str(exc)) from exc
            raise ConnectorError(str(exc)) from exc
        return resp.get("data", resp) if isinstance(resp, dict) else resp
```

- [ ] **Step 4: Green + lint + commit**

```
[COMPOSIO] Task 2a-2: shared Composio client wrapper with uniform error translation
```

---

## Task 3 — Google Drive connector (parallel worktree A)

**Files:**
- Create: `src/rag/connectors/gdrive.py`
- Create: `tests/unit/test_gdrive.py`
- Create: `tests/fixtures/cloud/gdrive_changes_list.json`
- Create: `tests/fixtures/cloud/gdrive_files_get.json`

**Composio actions used:**
- `GOOGLEDRIVE_GET_CHANGES_START_PAGE_TOKEN` — initial watermark
- `GOOGLEDRIVE_LIST_CHANGES` — delta listing (uses `pageToken`)
- `GOOGLEDRIVE_GET_FILE_METADATA` — for `fetch_content` metadata
- `GOOGLEDRIVE_DOWNLOAD_FILE` — bytes (or `EXPORT_FILE` for Google-native formats)

- [ ] **Step 1: Fixture capture** — Save anonymized real responses from a test Drive into `tests/fixtures/cloud/gdrive_*.json`. Must include: one added file, one modified file, one trashed (delete) file, one Google-native Doc (export path), one PDF (direct download).

- [ ] **Step 2: Write failing tests** (representative — full suite ~12 tests)

```python
from __future__ import annotations
import json
from pathlib import Path
from datetime import datetime, timezone
from unittest.mock import MagicMock
from rag.connectors.gdrive import GdriveConnector
from rag.types import ChangeEvent

FIXTURES = Path(__file__).parent.parent / "fixtures" / "cloud"

def _load(name): return json.loads((FIXTURES / name).read_text())

def test_list_changes_yields_one_event_per_change(tmp_path):
    composio = MagicMock()
    composio.execute.return_value = _load("gdrive_changes_list.json")
    store = ...  # MetadataStore fixture
    connector = GdriveConnector(composio=composio, store=store)
    events = list(connector.list_changes("acct_x", since=None))
    assert len(events) == 3
    assert any(e.operation == "delete" for e in events)
    assert all(isinstance(e, ChangeEvent) for e in events)

def test_list_changes_uses_stored_watermark(tmp_path):
    composio = MagicMock()
    composio.execute.return_value = _load("gdrive_changes_list.json")
    store = ...  # pre-populated: set_watermark("gdrive", "acct_x", "tok_42")
    connector = GdriveConnector(composio=composio, store=store)
    list(connector.list_changes("acct_x", since=None))
    args, kwargs = composio.execute.call_args
    assert kwargs.get("params", {}).get("pageToken") == "tok_42" or "pageToken" in str(args)

def test_list_changes_persists_new_watermark(tmp_path):
    composio = MagicMock()
    composio.execute.return_value = _load("gdrive_changes_list.json")  # includes newStartPageToken
    store = ...
    connector = GdriveConnector(composio=composio, store=store)
    list(connector.list_changes("acct_x", since=None))
    assert store.get_watermark("gdrive", "acct_x") is not None

def test_fetch_content_downloads_pdf_directly(tmp_path):
    composio = MagicMock()
    composio.execute.return_value = _load("gdrive_files_get.json")
    connector = GdriveConnector(composio=composio, store=...)
    raw = connector.fetch_content("acct_x", "file_pdf_id")
    assert raw.content_type == "application/pdf"
    assert raw.bytes_  # downloaded payload
    assert raw.source_url.startswith("https://drive.google.com/")

def test_fetch_content_exports_google_doc_as_docx(tmp_path):
    ...

def test_auth_failure_raises_connector_auth_error(tmp_path):
    from rag.connectors import ConnectorAuthError
    composio = MagicMock()
    composio.execute.side_effect = ConnectorAuthError("expired")
    connector = GdriveConnector(composio=composio, store=...)
    import pytest
    with pytest.raises(ConnectorAuthError):
        list(connector.list_changes("acct_x", since=None))
```

Red.

- [ ] **Step 3: Implement** (`src/rag/connectors/gdrive.py`)

Skeleton — agent fills in:

```python
"""Google Drive connector — delta sync via Drive v3 changes API, brokered by Composio."""
from __future__ import annotations
from datetime import datetime
from typing import Iterator
from rag.composio_client import ComposioClient
from rag.connectors import Connector, ConnectorAuthError
from rag.metadata import MetadataStore
from rag.types import ChangeEvent, RawDoc


class GdriveConnector:
    name = "gdrive"

    def __init__(self, *, composio: ComposioClient, store: MetadataStore):
        self._composio = composio
        self._store = store

    def list_changes(self, account: str, since: datetime | None) -> Iterator[ChangeEvent]:
        watermark = self._store.get_watermark(self.name, account)
        if watermark is None:
            # Seed: get start page token, treat as 'all current files' or empty depending on policy
            resp = self._composio.execute(
                "GOOGLEDRIVE_GET_CHANGES_START_PAGE_TOKEN", {}, account,
            )
            watermark = resp["startPageToken"]
            self._store.set_watermark(self.name, account, watermark)
            return iter([])  # nothing to ingest on first-seed run

        page_token: str | None = watermark
        while page_token:
            resp = self._composio.execute(
                "GOOGLEDRIVE_LIST_CHANGES",
                {"pageToken": page_token, "pageSize": 100,
                 "fields": "changes(removed,fileId,file(id,name,mimeType,modifiedTime,webViewLink)),nextPageToken,newStartPageToken"},
                account,
            )
            for change in resp.get("changes", []):
                if change.get("removed"):
                    yield ChangeEvent(
                        source=self.name, account=account,
                        doc_id=change["fileId"],
                        operation="delete",
                        modified_at=None,
                    )
                    continue
                f = change["file"]
                yield ChangeEvent(
                    source=self.name, account=account,
                    doc_id=f["id"],
                    operation="upsert",
                    modified_at=f.get("modifiedTime"),
                    metadata={"name": f.get("name"), "mimeType": f.get("mimeType"),
                              "webViewLink": f.get("webViewLink")},
                )
            page_token = resp.get("nextPageToken")
            if not page_token:
                # commit new watermark
                new_token = resp.get("newStartPageToken") or watermark
                self._store.set_watermark(self.name, account, new_token)

    def fetch_content(self, account: str, doc_id: str) -> RawDoc:
        meta = self._composio.execute(
            "GOOGLEDRIVE_GET_FILE_METADATA",
            {"fileId": doc_id, "fields": "id,name,mimeType,webViewLink,modifiedTime"},
            account,
        )
        mime = meta["mimeType"]
        # Google-native types → export as DOCX/PDF/etc.
        if mime.startswith("application/vnd.google-apps."):
            export_mime = {
                "application/vnd.google-apps.document": "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
                "application/vnd.google-apps.spreadsheet": "text/csv",
                "application/vnd.google-apps.presentation": "application/pdf",
            }.get(mime, "application/pdf")
            blob = self._composio.execute(
                "GOOGLEDRIVE_EXPORT_FILE", {"fileId": doc_id, "mimeType": export_mime}, account,
            )
            return RawDoc(
                source=self.name, account=account, doc_id=doc_id,
                bytes_=blob["content"], content_type=export_mime,
                filename=meta["name"], source_url=meta["webViewLink"],
            )
        # Direct binary download
        blob = self._composio.execute(
            "GOOGLEDRIVE_DOWNLOAD_FILE", {"fileId": doc_id}, account,
        )
        return RawDoc(
            source=self.name, account=account, doc_id=doc_id,
            bytes_=blob["content"], content_type=mime,
            filename=meta["name"], source_url=meta["webViewLink"],
        )
```

- [ ] **Step 4: Tests green + lint + format**

```bash
pytest tests/unit/test_gdrive.py -x
ruff check src/rag/connectors/gdrive.py tests/unit/test_gdrive.py
ruff format src/rag/connectors/gdrive.py tests/unit/test_gdrive.py
```

- [ ] **Step 5: Write `RESULTS.md`** in worktree root (template at the end of this plan).

- [ ] **Step 6: Commit on `feat/connector-gdrive`**

```
[GDRIVE] Task 2b-3: Google Drive connector with delta sync via Composio
```

---

## Task 4 — OneDrive connector (parallel worktree B)

**Files:**
- Create: `src/rag/connectors/onedrive.py`
- Create: `tests/unit/test_onedrive.py`
- Create: `tests/fixtures/cloud/onedrive_delta.json`

**Composio actions used:**
- `MICROSOFT_ONEDRIVE_DELTA_LIST` — `/me/drive/root/delta`
- `MICROSOFT_ONEDRIVE_GET_ITEM_METADATA`
- `MICROSOFT_ONEDRIVE_DOWNLOAD_ITEM`

Same TDD shape as Task 3. Watermark = the `@odata.deltaLink` token. Empty `since` → call `/delta` without `token=`; subsequent calls reuse the stored deltaLink to fetch only changes. `removed: {reason: "deleted"}` → `ChangeEvent(operation="delete")`.

Key tests:
- `test_first_run_uses_no_token_then_persists_deltaLink`
- `test_subsequent_run_uses_stored_deltaLink`
- `test_removed_item_yields_delete_event`
- `test_fetch_content_returns_bytes_and_webUrl`
- `test_auth_failure_propagates`

Commit:

```
[ONEDRIVE] Task 2b-4: OneDrive connector with Graph delta sync
```

---

## Task 5 — Gmail connector (parallel worktree C)

**Files:**
- Create: `src/rag/connectors/gmail.py`
- Create: `tests/unit/test_gmail.py`
- Create: `tests/fixtures/cloud/gmail_history.json`

**Composio actions used:**
- `GMAIL_GET_PROFILE` — initial `historyId`
- `GMAIL_LIST_HISTORY` — delta since `startHistoryId`
- `GMAIL_GET_MESSAGE` — to retrieve message + attachments
- `GMAIL_GET_ATTACHMENT` — for `attachment_only: true` mode

**Special semantics.** Gmail is the only connector where `attachment_only: true` (the config default) means: yield one `ChangeEvent` per **attachment**, not per message. `doc_id` becomes `{messageId}:{attachmentId}`. This keeps chunk-id uniqueness clean and lets the user RAG attachment PDFs without polluting the index with email bodies.

Key tests:
- `test_first_run_seeds_historyId`
- `test_attachment_only_yields_one_event_per_attachment`
- `test_attachment_only_skips_inline_images`  (filter by `Content-Disposition`)
- `test_full_message_mode_yields_one_event_per_message`  (when `attachment_only=False`)
- `test_history_pagination`
- `test_fetch_content_decodes_base64url_payload`
- `test_auth_failure_propagates`

Commit:

```
[GMAIL] Task 2b-5: Gmail connector with attachment-only delta sync
```

---

## Task 6 — Outlook connector (parallel worktree D)

**Files:**
- Create: `src/rag/connectors/outlook.py`
- Create: `tests/unit/test_outlook.py`
- Create: `tests/fixtures/cloud/outlook_delta.json`

**Composio actions used:**
- `MICROSOFT_OUTLOOK_LIST_MESSAGES_DELTA` — `/me/messages/delta`
- `MICROSOFT_OUTLOOK_GET_MESSAGE` — for body / metadata
- `MICROSOFT_OUTLOOK_LIST_ATTACHMENTS` + `MICROSOFT_OUTLOOK_GET_ATTACHMENT` — when `attachment_only=True`

Same `attachment_only` semantics as Gmail (Task 5). Watermark = the `@odata.deltaLink` token (same shape as OneDrive Task 4, different endpoint).

Key tests mirror Task 5; differ in API field names (e.g., `subject` vs `Subject`, `body.content` payload shape, attachment `contentBytes` base64).

Commit:

```
[OUTLOOK] Task 2b-6: Outlook connector with Graph mail delta sync
```

---

## Task 7 — CLI wiring + multi-source config example

**Files:**
- Modify: `src/rag/serve/cli.py` (specifically `_build`)
- Modify: `config.example.yaml`

- [ ] **Step 1: Extend `_build` connector registry**

In `cli._build`, after the existing `localfs` wire-up, add:

```python
from rag.composio_client import ComposioClient
from rag.connectors.gdrive import GdriveConnector
from rag.connectors.onedrive import OneDriveConnector
from rag.connectors.gmail import GmailConnector
from rag.connectors.outlook import OutlookConnector

composio = None
def _lazy_composio() -> ComposioClient:
    nonlocal composio
    if composio is None:
        composio = ComposioClient()  # reads COMPOSIO_API_KEY from env
    return composio

connector_registry = {
    "localfs":  lambda src: LocalfsConnector(paths=src.paths),
    "gdrive":   lambda src: GdriveConnector(composio=_lazy_composio(), store=meta_store),
    "onedrive": lambda src: OneDriveConnector(composio=_lazy_composio(), store=meta_store),
    "gmail":    lambda src: GmailConnector(composio=_lazy_composio(), store=meta_store,
                                            attachment_only=src.attachment_only),
    "outlook":  lambda src: OutlookConnector(composio=_lazy_composio(), store=meta_store,
                                              attachment_only=src.attachment_only),
}
```

Account maps come from `src.accounts` (list per source kind, already in config schemas).

- [ ] **Step 2: Refresh `config.example.yaml`** — show one source of each kind, with comments on how to obtain `accounts:` IDs from Composio.

- [ ] **Step 3: Smoke test** — `rag sync --dry-run` against the example config (with mocked Composio) must not crash. Run `rag status` to confirm SQLite watermark table exists.

Commit:

```
[CLI] Task 2c-7: wire cloud connectors into _build; multi-source config example
```

---

## Task 8 — Integration end-to-end (gated)

**Files:**
- Create: `tests/integration/test_e2e_cloud.py`

Mirrors `tests/integration/test_e2e.py`. Skips per connector if its `COMPOSIO_*_ACCOUNT_ID` env var is unset. For each provided account:
- Seed (first `rag sync` should populate the watermark, ingest nothing or initial set)
- Round-trip (`rag query "..."` returns a citation pointing back into that cloud account)
- Re-sync is a no-op if nothing changed (asserts on metadata table counts)

Commit:

```
[E2E-CLOUD] Task 2c-8: integration test for cloud connectors (gated on -m integration)
```

---

## Task 9 — Documentation refresh

**Files:**
- Modify: `README.md` — flip status, add Composio prereq, multi-cloud quickstart
- Modify: `docs/ARCHITECTURE.md` — connector deep-dive section + watermark semantics
- Modify: `docs/CODEMAPS/rag.md` — add `composio_client.py` + four new connector files
- Modify: `docs/SETUP.md` — Composio account setup walkthrough

Commit:

```
[DOCS] Task 2c-9: Phase 2 documentation refresh
```

---

## Validation gates — Plan 2 acceptance criteria

A Plan-2 merge into `main` is acceptable only when ALL of the following pass:

1. `pytest` (unit only): all green, total tests > 80.
2. `pytest -m integration`: green for at least one cloud connector (the others may skip if account env vars unset).
3. `ruff check .` and `ruff format --check .`: zero diagnostics.
4. `rag sync` works end-to-end against a config that mixes `localfs` + at least one cloud source.
5. `rag query` returns citations whose `source_url` is a real `https://...` for cloud-sourced answers (not a `file://`).
6. Deleted cloud files (Drive trash, OneDrive delete) cause `index.delete_by_doc_id` to fire and disappear from `rag query` results on the next `rag sync`.
7. `.agent/progress.md` and `.agent/tasks.json` updated; `state.json` reflects Phase 2 complete.

---

## RESULTS.md template (each worktree agent produces this)

```markdown
# Results — feat/connector-<vendor>

## Changes made
- src/rag/connectors/<vendor>.py — new (X LOC)
- tests/unit/test_<vendor>.py — new (Y LOC, N test cases)
- tests/fixtures/cloud/<vendor>_*.json — new

## Composio actions used
- Action 1
- Action 2
...

## Watermark semantics
[How this connector decides what's "new since last sync"]

## Edge cases handled
- Auth expiry → ConnectorAuthError
- Rate limit → ConnectorRateLimitError
- Deletions → ChangeEvent(operation="delete")
- [vendor-specific]

## Tests
- N unit tests, all green via `pytest tests/unit/test_<vendor>.py`
- Ruff clean
- NOT run: integration test (deferred to Task 8 on main)

## Known limitations
- [e.g., no per-folder filtering yet; supports full account scope only]
- [e.g., shared drives not handled — punted to Plan 3]

## Open questions for reviewer
- [Anything that wants a second pair of eyes]
```

---

## Out of scope for Plan 2 (deferred to Plan 3+)

- Shared drives (Drive) and shared mailboxes (Outlook)
- Per-folder include/exclude rules at the connector layer (config schema allows `include_paths` for Drive; not yet wired)
- Encrypted attachments (PGP, S/MIME)
- Calendar items, contacts, OneNote, Teams chats
- A scheduled / daemon-mode sync (currently always invoked via `rag sync`)
- Multi-account quota balancing
