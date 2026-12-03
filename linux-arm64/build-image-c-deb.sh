#!/usr/bin/env bash
exec bash "$(dirname -- "$(readlink -f -- "$0")")/build-aetherstudy-deb.sh" Image-C "$@"
