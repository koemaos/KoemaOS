#!/bin/bash
# SPDX-License-Identifier: LGPL-2.1-or-later
# Based on anaconda-webui's src/scripts/cockpit-coproc-wrapper.sh (Copyright (C) 2023 Red Hat, Inc.).
# The web service of the installer: cockpit-ws talks straight to a cockpit-bridge started here
# (--local-session=-, no login), so it answers ONLY on 127.0.0.1. No remote mode, no TLS proxy.
# Arch: cockpit-ws is in /usr/lib/cockpit, cockpit-bridge in /usr/bin.
set -eu

coproc BRIDGE { cockpit-bridge; }

exec /usr/lib/cockpit/cockpit-ws --local-session=- -p 80 -a 127.0.0.1 <&"${BRIDGE[0]}" >&"${BRIDGE[1]}"
