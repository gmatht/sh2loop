#!/bin/sh
echo "--- bash: ${!ref:0:2} with ref=hello ---"
ref=hello
echo "${!ref:0:2}"
