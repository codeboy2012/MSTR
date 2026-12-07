#!/bin/bash
# Double-click this in Finder to open the MSTR status app for this clone.
# It is read-only: it asks the patch script for a JSON snapshot and renders it.
cd "$(dirname "$0")" || exit 1
exec bash ./install.sh --ui
