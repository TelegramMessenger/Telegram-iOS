#!/bin/bash
# Runs a Python test script with its arguments (the sh_test args: the script first, then its inputs).
exec python3 "$@"
