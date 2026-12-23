#!/bin/bash
# Runs a wr_test binary (its path is the first argument) for the category its target sets in WR_TEST_CATEGORY
# (Tests/wr_test.h): one binary, several test targets, as the BUILD defines them.
exec "$@"
