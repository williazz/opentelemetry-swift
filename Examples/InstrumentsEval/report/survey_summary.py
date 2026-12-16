#!/usr/bin/env python3
# Copyright The OpenTelemetry Authors
# SPDX-License-Identifier: Apache-2.0
"""Summarise a mac/survey.sh output dir into simulator-survey.tsv or device-survey.tsv.

  survey_summary.py <survey dir>

A table the device survey counted app rows for reads `schema:rows/app rows`."""
import glob
import os
import re
import sys

os.chdir(sys.argv[1])
for done in sorted(glob.glob("*.done")):
    name = done[:-5]
    log = open(name + ".log", errors="ignore").read() if os.path.exists(name + ".log") else ""
    rows = [line.rstrip("\n").split("\t") for line in open(name + ".tables.tsv")] if os.path.exists(name + ".tables.tsv") else []
    nonempty = ["%s:%s%s" % (r[0], r[1], "/" + r[2] if len(r) > 2 else "") for r in rows
                if len(r) > 1 and r[1].isdigit() and int(r[1]) > 0]
    match = re.search(r"(not supported|cannot|Cannot|unsupported|Unsupported|refus|error|Error)[^\n]{0,140}", log)
    error = match.group(0) if match and not nonempty else ""
    print("%s\ttables=%d\tnonempty=%d\t%s\t%s" % (name, len(rows), len(nonempty), " ".join(nonempty)[:260], error[:150]))
