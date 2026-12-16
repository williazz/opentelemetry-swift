# Copyright The OpenTelemetry Authors
# SPDX-License-Identifier: Apache-2.0
"""Reads tables that `xctrace export --xpath` wrote.

xctrace writes each value once with an `id` and refers back to it with `ref`, so a row's cells
are resolved against every element seen so far in the file. Each row becomes a dict keyed by the
schema's column mnemonics, holding the resolved Element; `num`, `fmt` and `text` read them.
"""

import gzip
import xml.etree.ElementTree as ET


def _open(path):
    return gzip.open(path, "rb") if path.endswith(".gz") else open(path, "rb")


def load(path):
    with _open(path) as f:
        root = ET.parse(f).getroot()
    by_id = {}
    for element in root.iter():
        identifier = element.get("id")
        if identifier is not None:
            by_id[identifier] = element
    rows = []
    for node in root.iter("node"):
        schema = node.find("schema")
        if schema is None:
            continue
        columns = [column.findtext("mnemonic") for column in schema.findall("col")]
        for row in node.findall("row"):
            cells = {}
            for column, cell in zip(columns, list(row)):
                cells[column] = resolve(cell, by_id)
            rows.append(Row(cells, by_id))
    return rows


def resolve(element, by_id):
    reference = element.get("ref")
    return by_id.get(reference, element) if reference is not None else element


class Row(dict):
    def __init__(self, cells, by_id):
        super().__init__(cells)
        self.by_id = by_id

    def element(self, column):
        return self.get(column)

    def num(self, column, default=None):
        element = self.get(column)
        if element is None or element.tag == "sentinel":
            return default
        text = (element.text or "").strip()
        if not text:
            return default
        try:
            return int(text)
        except ValueError:
            try:
                return float(text)
            except ValueError:
                return default

    def fmt(self, column, default=None):
        element = self.get(column)
        return default if element is None else element.get("fmt", default)

    def text(self, column, default=None):
        element = self.get(column)
        if element is None:
            return default
        return element.get("fmt") or (element.text or "").strip() or default

    def child(self, column, tag):
        """The first descendant with `tag` of a structured cell (a thread's process, say), resolved."""
        element = self.get(column)
        if element is None:
            return None
        for descendant in element.iter(tag):
            return resolve(descendant, self.by_id)
        return None


def frames(element, by_id):
    """Symbol names of a backtrace cell, innermost first."""
    if element is None:
        return []
    names = []
    for frame in element.iter("frame"):
        frame = resolve(frame, by_id)
        names.append(frame.get("name") or frame.get("addr") or "?")
    return names
