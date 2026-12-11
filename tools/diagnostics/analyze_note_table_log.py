#!/usr/bin/env python3
"""Summarize Observant table diagnostics and Flutter test failures.

Usage:
  python3 tools/diagnostics/analyze_note_table_log.py flutter-test.log
  python3 tools/diagnostics/analyze_note_table_log.py flutter-test.log --output table-diagnosis.md

No third-party packages are required. The parser never reads project data; it
only scans the supplied text log and [NOTE_TABLE_DIAG] records.
"""
from __future__ import annotations

import argparse
from collections import Counter, defaultdict
import json
from pathlib import Path
import re
import sys
from typing import Any

PREFIX = "[NOTE_TABLE_DIAG]"
FAIL_MARKER = re.compile(r"\[E\]\s*$")
WARNING_MARKER = re.compile(r"\bwarning\s+•")
ERROR_MARKER = re.compile(r"\berror\s+•")


def parse_log(paths: list[Path]) -> tuple[list[dict[str, Any]], list[str], list[str], list[str]]:
    events: list[dict[str, Any]] = []
    failed_tests: list[str] = []
    analyzer_warnings: list[str] = []
    analyzer_errors: list[str] = []

    for path in paths:
        try:
            lines = path.read_text(encoding="utf-8", errors="replace").splitlines()
        except OSError as exc:
            raise RuntimeError(f"Cannot read {path}: {exc}") from exc

        in_failure_summary = False
        for line in lines:
            if PREFIX in line:
                payload = line.split(PREFIX, 1)[1].strip()
                first = payload.find("{")
                last = payload.rfind("}")
                if first >= 0 and last > first:
                    try:
                        record = json.loads(payload[first : last + 1])
                    except json.JSONDecodeError:
                        record = None
                    if isinstance(record, dict):
                        record.setdefault("_source", path.name)
                        events.append(record)

            if WARNING_MARKER.search(line):
                analyzer_warnings.append(line.strip())
            if ERROR_MARKER.search(line):
                analyzer_errors.append(line.strip())

            if "Failing tests:" in line:
                in_failure_summary = True
                continue
            if in_failure_summary:
                candidate = line.strip()
                if candidate.startswith("/") and ".dart:" in candidate:
                    failed_tests.append(candidate)
                    continue
                if not candidate:
                    continue
                if candidate.startswith("..."):
                    failed_tests.append(candidate)
                    continue
                if "Process completed" in candidate or candidate.startswith("##["):
                    in_failure_summary = False

            if FAIL_MARKER.search(line):
                # Expanded Flutter output embeds the test path and description
                # before [E]. Keep the full suffix for reproducible identification.
                marker = " [E]"
                text = line[: line.rfind(marker)].strip()
                if ".dart:" in text:
                    text = text.split(".dart:", 1)[1].strip()
                if text and text not in failed_tests:
                    failed_tests.append(text)

    return events, failed_tests, analyzer_warnings, analyzer_errors


def fmt(value: Any) -> str:
    if value is None:
        return "—"
    if isinstance(value, bool):
        return "yes" if value else "no"
    return str(value)


def build_report(
    paths: list[Path],
    events: list[dict[str, Any]],
    failed_tests: list[str],
    warnings: list[str],
    errors: list[str],
) -> str:
    event_counts = Counter(str(item.get("event", "unknown")) for item in events)
    table_counts: dict[str, Counter[str]] = defaultdict(Counter)
    trace_events: dict[str, list[dict[str, Any]]] = defaultdict(list)
    reasons: Counter[str] = Counter()

    for item in events:
        event = str(item.get("event", "unknown"))
        table_id = str(item.get("tableId", "(editor/global)"))
        table_counts[table_id][event] += 1
        trace_id = item.get("traceId")
        if trace_id is not None:
            trace_events[str(trace_id)].append(item)
        details = item.get("details")
        if isinstance(details, dict) and event == "table.pointer.rejected":
            reasons[str(details.get("reason", "unspecified"))] += 1

    lines: list[str] = [
        "# Observant — تشخيص تفاعل جداول الملاحظات",
        "",
        f"ملفات السجل: {', '.join(path.name for path in paths)}",
        f"سجلات التتبع المقروءة: **{len(events)}**",
        f"الاختبارات الفاشلة المرصودة: **{len(failed_tests)}**",
        f"تحذيرات التحليل الساكن: **{len(warnings)}** | أخطاء التحليل: **{len(errors)}**",
        "",
        "> السجلات لا تحتوي نصوص خلايا الملاحظات؛ التتبع يسجل المعرّف، الإحداثيات، حالات التركيز، وأطوال النص فقط.",
        "",
        "## الاختبارات الفاشلة",
    ]
    if failed_tests:
        lines.extend(f"- `{name}`" for name in failed_tests)
    else:
        lines.append("لم يُعثر على علامة `[E]` أو قائمة `Failing tests:` في السجل.")

    lines.extend(["", "## تحذيرات وأخطاء التحليل"])
    if warnings or errors:
        lines.extend(f"- **warning:** `{item}`" for item in warnings)
        lines.extend(f"- **error:** `{item}`" for item in errors)
    else:
        lines.append("لم يُعثر على رسائل analyzer من نمط warning/error في الملفات المقدمة.")

    lines.extend(["", "## ملخص أحداث التتبع"])
    if not events:
        lines.extend([
            "لم توجد سجلات `[NOTE_TABLE_DIAG]`.",
            "هذا يعني أن الملف غالباً سُجل قبل تطبيق حزمة التشخيص، أو أن الاختبارات لم تصل إلى مسارات التفاعل المسجلة.",
            "أعد تشغيل الاختبارات بعد تطبيق الحزمة ثم مرّر السجل الجديد إلى هذا المحلل.",
        ])
    else:
        for event, count in sorted(event_counts.items()):
            lines.append(f"- `{event}`: **{count}**")

    if reasons:
        lines.extend(["", "### أسباب رفض معالجة اللمس"])
        lines.extend(f"- `{reason}`: **{count}**" for reason, count in reasons.most_common())

    lines.extend(["", "## التفصيل حسب الجدول"])
    if table_counts:
        for table_id, counts in sorted(table_counts.items()):
            total = sum(counts.values())
            lines.append(f"### `{table_id}` — {total} حدث")
            for event, count in sorted(counts.items()):
                lines.append(f"- `{event}`: {count}")
    else:
        lines.append("لا توجد أحداث مجمّعة حسب الجدول.")

    # Deterministic heuristics: these identify where the chain stopped; they do
    # not claim a source-code root cause without corresponding trace evidence.
    hypotheses: list[str] = []
    if events:
        begins = [e for e in events if e.get("event") == "editor.pointer.dispatch_begin"]
        dispatched_tables = [e for e in events if e.get("event") == "editor.pointer.dispatch_table"]
        hits = [e for e in events if e.get("event") == "table.pointer.cell_hit"]
        activations = [e for e in events if e.get("event") == "table.cell.activation_started"]
        focus_requests = [e for e in events if e.get("event") == "table.cell.focus_requested"]
        focus_true = [
            e for e in events
            if e.get("event") == "editor.focus.callback"
            and isinstance(e.get("details"), dict)
            and e["details"].get("hasFocus") is True
        ]
        menus = [e for e in events if e.get("event") == "table.menu.open_requested"]
        keys = [e for e in events if e.get("event") == "table.keyboard.received"]

        if not begins:
            hypotheses.append("لم يصل أي حدث إلى callbacks الخاصة بـ Quill (onTapDown/onTapUp/long-press). افحص هل الاختبار يرسل المؤشر إلى QuillEditor أم إلى عنصر آخر.")
        elif not dispatched_tables:
            hypotheses.append("Quill استدعى dispatcher لكن لا يوجد جدول مسجل وقت الحدث؛ افحص دورة حياة تسجيل/إلغاء تسجيل table embeds.")
        elif not hits:
            hypotheses.append("الـ dispatcher استدعى الجداول لكن لم يسجل أي cell_hit؛ راجع أحداث table.pointer.rejected والإحداثيات وحدود RenderBox.")
        if hits and not activations:
            hypotheses.append("تم تحديد خلية لكن لم يصل طلب تفعيلها؛ افحص تسلسل tap-down مقابل tap-up أو long-press.")
        if activations and not focus_requests:
            hypotheses.append("بدأ تفعيل الخلية لكن لم يسجل طلب تركيز بعد الإطار؛ افحص إعادة البناء/حالة mounted/readOnly.")
        if focus_requests and not focus_true:
            hypotheses.append("طُلب تركيز TextField لكن لم يصل إشعار hasFocus=true إلى NoteUnifiedEditor؛ افحص FocusNode وموضع TextField في الشجرة.")
        if failed_tests and any("keyboard" in item.lower() or "tab" in item.lower() or "arrow" in item.lower() for item in failed_tests) and not keys:
            hypotheses.append("اختبارات لوحة المفاتيح فشلت ولا توجد أحداث table.keyboard.received؛ غالباً لم يصل التركيز إلى معالج لوحة مفاتيح الخلية.")
        if any("context_menu" in item.lower() or "menu" in item.lower() or "long press" in item.lower() for item in failed_tests) and not menus:
            hypotheses.append("اختبارات القائمة/الضغط المطوّل فشلت ولم تسجل table.menu.open_requested؛ انظر إلى dispatch وcell_hit وtable.menu.rejected.")
        if not hypotheses:
            hypotheses.append("سلسلة الأحداث المسجلة لا تكفي وحدها لتعيين سبب وحيد؛ راجع تسلسل traceId حول أول اختبار فاشل.")
    else:
        hypotheses.append("لا يمكن استنتاج موضع توقف التفاعل من هذا السجل لأنه لا يحتوي سجلات التشخيص الجديدة.")

    lines.extend(["", "## مؤشرات أولية — ليست حكماً نهائياً"])
    lines.extend(f"- {item}" for item in hypotheses)

    lines.extend(["", "## تسلسل traceId"])
    if trace_events:
        for trace_id in sorted(
            trace_events,
            key=lambda value: (not value.isdigit(), int(value) if value.isdigit() else value),
        ):
            sequence = trace_events[trace_id]
            parts = []
            for item in sequence:
                event = str(item.get("event", "unknown"))
                table_id = item.get("tableId")
                details = item.get("details") if isinstance(item.get("details"), dict) else {}
                reason = details.get("reason")
                handled = details.get("handled")
                suffix = []
                if table_id is not None:
                    suffix.append(str(table_id))
                if reason is not None:
                    suffix.append(f"reason={reason}")
                if handled is not None:
                    suffix.append(f"handled={handled}")
                parts.append(event + (" [" + ", ".join(suffix) + "]" if suffix else ""))
            lines.append(f"- **{trace_id}:** " + " → ".join(parts))
    else:
        lines.append("لا توجد معرفات traceId في السجل.")

    lines.extend([
        "",
        "## ما يلزم إرساله للتحليل التالي",
        "أرسل ملف `flutter-test.log` كاملاً مع هذا التقرير، ولا ترسل ملخص GitHub Actions وحده. لا تحذف أسطر `[NOTE_TABLE_DIAG]` أو مقاطع exception/stack trace.",
        "",
    ])
    return "\n".join(lines)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("logs", nargs="+", type=Path, help="Flutter test/analyze log file(s)")
    parser.add_argument("--output", type=Path, help="Write the Markdown report to this path")
    args = parser.parse_args()

    try:
        events, failures, warnings, errors = parse_log(args.logs)
        report = build_report(args.logs, events, failures, warnings, errors)
    except RuntimeError as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 2

    if args.output:
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(report, encoding="utf-8")
        print(f"Diagnosis report written: {args.output}")
    else:
        print(report)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
