#!/bin/sh
# The app starts its bundled backend (/opt/resonance/backend) itself when needed.
exec /opt/resonance/app/resonance "$@"
