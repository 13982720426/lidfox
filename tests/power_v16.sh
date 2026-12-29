#!/bin/bash
set -eu
cd "$(dirname "$0")/.."

build/lidfox-power --self-test
