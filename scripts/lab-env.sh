# shellcheck shell=bash
# Lab environment for the course exercises. Source this file, do not run it:
#
#   . scripts/lab-env.sh
#
# It makes every exercise run offline from the pre-seeded model cache. With
# HF_HUB_OFFLINE set to 1 a missing file is an error, not a quiet download, so
# you always know which file an exercise really used.
#
# scripts/prefetch.sh is the one exception. Its whole job is to be online, so it
# overrides HF_HUB_OFFLINE for its own run and leaves your shell alone.
#
# This file sits beside models.env and, like it, only sets variables.

# The cache lives in one place. A cache somewhere else is honoured when you set
# COURSE_MODEL_CACHE before sourcing this file.
COURSE_MODEL_CACHE="${COURSE_MODEL_CACHE:-/srv/course-models}"
export COURSE_MODEL_CACHE

# The Hugging Face cache, kept inside the course cache and outside $HOME.
HF_HOME="$COURSE_MODEL_CACHE/hf"
export HF_HOME

# A cache miss fails instead of reaching for the network.
HF_HUB_OFFLINE=1
export HF_HUB_OFFLINE

# The llama.cpp side of the same switch. The hub variable above does not cover
# the engine's own download path.
LLAMA_ARG_OFFLINE=1
export LLAMA_ARG_OFFLINE

# Without this the Hugging Face client reports transfer performance to the
# storage service.
HF_HUB_DISABLE_TELEMETRY=1
export HF_HUB_DISABLE_TELEMETRY
DO_NOT_TRACK=1
export DO_NOT_TRACK

# Without this the client contacts PyPI at startup to look for a newer version.
HF_HUB_DISABLE_UPDATE_CHECK=1
export HF_HUB_DISABLE_UPDATE_CHECK
