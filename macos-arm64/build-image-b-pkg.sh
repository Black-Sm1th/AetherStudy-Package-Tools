#!/bin/bash
exec "$(cd "$(dirname "$0")" && pwd)/build-aetherstudy-pkg.sh" Image-B "$@"
