#!/bin/bash
# DcSctpTransport registers callbacks on the DTLS transport it is given (ConnectTransportSignals) and never removes
# them: M159's ~DcSctpTransport does not, and DisconnectTransportSignals has no caller. Our custom engines keep that
# DTLS transport after the SCTP transport is gone, so ~SctpDataChannelProviderInterfaceImpl removes each registration
# under DcSctpTransport's tag. This test fails when the two lists differ, e.g. after a WebRTC bump adds a registration:
# add its removal to the provider (sctp_data_channel_provider_test then shows the callbacks reach no one).
#   dcsctp_registrations_test.sh <dcsctp_transport.cc> <SctpDataChannelProviderInterfaceImpl.cpp>
set -u
WEBRTC_SOURCE=$1
PROVIDER_SOURCE=$2

# The removal each registration needs.
removal_for() {
    case "$1" in
        Subscribe*) echo "Unsubscribe${1#Subscribe}" ;;
        Register*) echo "Deregister${1#Register}" ;;
        SetOnCloseCallback) echo "SetOnCloseCallback" ;;
        *) echo "UNKNOWN:$1" ;;
    esac
}

# Every registration DcSctpTransport makes on its transport, as the removal it needs.
registrations=$(grep -oE 'transport_->(Subscribe|Register|SetOn|Add|Connect)[A-Za-z]*\(' "$WEBRTC_SOURCE" \
    | sed -E 's/^transport_->//; s/\($//' | sort -u)
expected=$(for name in $registrations; do removal_for "$name"; done | sort -u)
# What the provider removes.
actual=$(grep -oE '_transportChannel->(Unsubscribe|Deregister|SetOnClose)[A-Za-z]*\(' "$PROVIDER_SOURCE" \
    | sed -E 's/^_transportChannel->//; s/\($//' | sort -u)

if [ -z "$expected" ]; then
    echo "FAIL: found no registration in $WEBRTC_SOURCE (did DcSctpTransport move or rename its transport_?)"
    exit 1
fi
if [ "$expected" != "$actual" ]; then
    echo "FAIL: DcSctpTransport's registrations on its DTLS transport and the provider's removals differ."
    echo "DcSctpTransport needs removed:"; echo "$expected" | sed 's/^/  /'
    echo "~SctpDataChannelProviderInterfaceImpl removes:"; echo "$actual" | sed 's/^/  /'
    echo "Add the missing removal under DcSctpTransport's tag (an UNKNOWN: line is a registration kind this test cannot map)."
    exit 1
fi
echo "ok: $(echo "$expected" | tr '\n' ' ')"
