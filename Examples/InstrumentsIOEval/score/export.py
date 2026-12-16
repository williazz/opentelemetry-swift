# Copyright The OpenTelemetry Authors
# SPDX-License-Identifier: Apache-2.0
"""export.py <trace> <out dir> <schema>...: writes each table as <out dir>/<schema>.json, a list of rows of
{column: [raw, formatted]}, resolving xctrace's id/ref sharing, so scoring needs no trace."""
import json
import subprocess
import sys
import xml.etree.ElementTree as ET


def table(trace, schema):
    xml = subprocess.run(
        ["xcrun", "xctrace", "export", "--input", trace, "--xpath",
         f'/trace-toc/run[@number="1"]/data/table[@schema="{schema}"]'],
        capture_output=True, text=True, timeout=600).stdout
    if not xml.strip():
        return []
    root = ET.fromstring(xml)
    ids, rows = {}, []
    for node in root.findall(".//node"):
        schema_el = node.find("schema")
        if schema_el is None:
            continue
        cols = [c.findtext("mnemonic") for c in schema_el.findall("col")]
        for row in node.findall("row"):
            out = {}
            for col, el in zip(cols, row):
                if el.get("ref"):
                    el = ids.get(el.get("ref"), el)
                else:
                    for sub in el.iter():
                        if sub.get("id"):
                            ids[sub.get("id")] = sub
                out[col] = [el.text, el.get("fmt")]
            rows.append(out)
    return rows


if __name__ == "__main__":
    trace, out = sys.argv[1], sys.argv[2]
    for schema in sys.argv[3:]:
        with open(f"{out}/{schema}.json", "w") as f:
            json.dump(table(trace, schema), f)
