#!/bin/bash
# Runs a Python test script with its arguments (an sh_test's args: the script first, then its inputs).
exec python3 "$@"
