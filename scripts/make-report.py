"""Write a Markdown conformance summary for any ledger implementation."""
import argparse
from pathlib import Path
import sys

from dataset import read_corpus, strict
from reports import render

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("corpus", type=Path)
parser.add_argument("report", type=Path)
args = parser.parse_args()
try:
    paths = (sample.path for sample in read_corpus(args.corpus))
    sys.stdout.buffer.write(render(paths, strict(args.report.read_bytes())).encode())
except (ValueError, KeyError, OSError) as exc:
    parser.exit(2, f"{exc}\n")
