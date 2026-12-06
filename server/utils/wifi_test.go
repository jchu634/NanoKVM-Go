package utils

import (
	"net"
	"path/filepath"
	"runtime"
	"testing"
)

func TestParseWiFiDetailsIncludesIDString(t *testing.T) {
	t.Parallel()

	details := parseWiFiDetails([]byte("bssid=04:f4:1c:f2:b8:c6\nssid=Sipeed\nid=0\nid_str=nanokvm-band:5G\nfreq=5320\nwpa_state=COMPLETED\n"))

	if details.SSID != "Sipeed" {
		t.Fatalf("SSID = %q, want Sipeed", details.SSID)
	}
	if details.IDString != "nanokvm-band:5G" {
		t.Fatalf("IDString = %q, want nanokvm-band:5G", details.IDString)
	}
	if details.Freq != "5320" {
		t.Fatalf("Freq = %q, want 5320", details.Freq)
	}
}

func TestParseWiFiDetailsPreservesEqualsAndDecodesSSID(t *testing.T) {
	t.Parallel()

	details := parseWiFiDetails([]byte("ssid=Lab=\\xe4\\xb8\\xad\nid_str=vendor=value\n"))

	if details.SSID != "Lab=中" {
		t.Fatalf("SSID = %q, want %q", details.SSID, "Lab=中")
	}
	if details.IDString != "vendor=value" {
		t.Fatalf("IDString = %q, want vendor=value", details.IDString)
	}
}

func TestQueryWPACtrlSocket(t *testing.T) {
	if runtime.GOOS == "windows" {
		t.Skip("unixgram sockets are not supported on Windows")
	}

	socketPath := filepath.Join(t.TempDir(), "wlan0")
	serverConn, err := net.ListenUnixgram("unixgram", &net.UnixAddr{Name: socketPath, Net: "unixgram"})
	if err != nil {
		t.Fatalf("ListenUnixgram: %v", err)
	}
	defer serverConn.Close()

	done := make(chan error, 1)
	go func() {
		buf := make([]byte, 256)
		n, addr, readErr := serverConn.ReadFromUnix(buf)
		if readErr != nil {
			done <- readErr
			return
		}
		if string(buf[:n]) != "STATUS" {
			done <- nil
			return
		}
		_, writeErr := serverConn.WriteToUnix([]byte("ssid=TestNet\nwpa_state=COMPLETED\n"), addr)
		done <- writeErr
	}()

	out, err := queryWPACtrlSocket(socketPath, "STATUS")
	if err != nil {
		t.Fatalf("queryWPACtrlSocket: %v", err)
	}
	if err := <-done; err != nil {
		t.Fatalf("mock wpa server: %v", err)
	}

	details := parseWiFiDetails(out)
	if details.SSID != "TestNet" || details.WPAState != "COMPLETED" {
		t.Fatalf("unexpected details: %+v", details)
	}
}
