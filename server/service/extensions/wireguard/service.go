package wireguard

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"NanoKVM-Server/proto"

	"github.com/gin-gonic/gin"
)

const (
	defaultIface      = "wg0"
	defaultConfigPath = "/etc/wireguard/wg0.conf"
	wgServiceUnit     = "wg-quick@wg0.service"
	ddnsTimerUnit     = "wg-reresolve-dns@wg0.timer"
	maxConfigBytes    = 32 * 1024
)

type Service struct {
	iface      string
	configPath string
	operation  atomic.Int32
}

var defaultService = sync.OnceValue(NewService)

func DefaultService() *Service { return defaultService() }

func NewService() *Service {
	return &Service{
		iface:      defaultIface,
		configPath: defaultConfigPath,
	}
}

type parsedConfig struct {
	privateKey          string
	address             string
	fwMark              string
	peerPublicKey       string
	endpoint            string
	allowedIPs          string
	persistentKeepalive int
	hasPlaceholder      bool
	hasDefaultRoute     bool
}

func parseWireGuardConfig(raw string) parsedConfig {
	var cfg parsedConfig
	section := ""
	for _, line := range strings.Split(raw, "\n") {
		if idx := strings.IndexByte(line, '#'); idx >= 0 {
			line = line[:idx]
		}
		line = strings.TrimSpace(line)
		if line == "" {
			continue
		}
		if strings.HasPrefix(line, "[") && strings.HasSuffix(line, "]") {
			section = strings.ToLower(strings.TrimSpace(line[1 : len(line)-1]))
			continue
		}
		k, v, ok := strings.Cut(line, "=")
		if !ok {
			continue
		}
		key := strings.ToLower(strings.TrimSpace(k))
		val := strings.TrimSpace(v)
		if strings.Contains(val, "REPLACE_ME") {
			cfg.hasPlaceholder = true
		}
		switch section {
		case "interface":
			switch key {
			case "privatekey":
				cfg.privateKey = val
			case "address":
				cfg.address = val
			case "fwmark":
				cfg.fwMark = val
			}
		case "peer":
			switch key {
			case "publickey":
				if cfg.peerPublicKey == "" {
					cfg.peerPublicKey = val
				}
			case "endpoint":
				if cfg.endpoint == "" {
					cfg.endpoint = val
				}
			case "allowedips":
				if cfg.allowedIPs == "" {
					cfg.allowedIPs = val
				}
				for _, cidr := range strings.Split(val, ",") {
					c := strings.TrimSpace(cidr)
					if c == "0.0.0.0/0" || c == "::/0" {
						cfg.hasDefaultRoute = true
					}
				}
			case "persistentkeepalive":
				if n, err := strconv.Atoi(val); err == nil {
					cfg.persistentKeepalive = n
				}
			}
		}
	}
	return cfg
}

// ensureFwMarkForDefaultRoute injects `FwMark = 51820` under [Interface] when
// AllowedIPs includes a default route (0.0.0.0/0 or ::/0) and no FwMark is set.
// This works around a GotaTun UAPI issue where wg-quick's post-setconf
// `wg set <iface> fwmark 51820` fails with EADDRINUSE while re-binding the UDP port.
func ensureFwMarkForDefaultRoute(raw string) string {
	cfg := parseWireGuardConfig(raw)
	if !cfg.hasDefaultRoute || cfg.fwMark != "" {
		return raw
	}
	lines := strings.Split(raw, "\n")
	out := make([]string, 0, len(lines)+1)
	inserted := false
	for _, line := range lines {
		out = append(out, line)
		if !inserted && strings.EqualFold(strings.TrimSpace(line), "[Interface]") {
			out = append(out, "FwMark = 51820")
			inserted = true
		}
	}
	return strings.Join(out, "\n")
}

func validateWireGuardConfig(raw string) error {
	trimmed := strings.TrimSpace(raw)
	if trimmed == "" {
		return errors.New("emptyConfig")
	}
	cfg := parseWireGuardConfig(raw)
	if cfg.privateKey == "" {
		return errors.New("missingPrivateKey")
	}
	if cfg.address == "" {
		return errors.New("missingAddress")
	}
	if cfg.peerPublicKey == "" {
		return errors.New("missingPeerPublicKey")
	}
	if cfg.hasPlaceholder {
		return errors.New("containsPlaceholder")
	}
	return nil
}

func runCmd(ctx context.Context, name string, args ...string) (string, error) {
	cmd := exec.CommandContext(ctx, name, args...)
	var out bytes.Buffer
	cmd.Stdout = &out
	cmd.Stderr = &out
	err := cmd.Run()
	return strings.TrimSpace(out.String()), err
}

func derivePublicKey(ctx context.Context, privateKey string) string {
	if privateKey == "" || strings.Contains(privateKey, "REPLACE_ME") {
		return ""
	}
	cmd := exec.CommandContext(ctx, "wg", "pubkey")
	cmd.Stdin = strings.NewReader(privateKey + "\n")
	out, err := cmd.Output()
	if err != nil {
		return ""
	}
	return strings.TrimSpace(string(out))
}

func isInstalled() bool {
	if _, err := exec.LookPath("wg"); err != nil {
		return false
	}
	if _, err := exec.LookPath("wg-quick"); err != nil {
		return false
	}
	if _, err := exec.LookPath("gotatun"); err == nil {
		return true
	}
	if _, err := exec.LookPath("wireguard-go"); err == nil {
		return true
	}
	return false
}

func detectBackend(ctx context.Context) string {
	if path, err := exec.LookPath("gotatun"); err == nil {
		if out, err := runCmd(ctx, path, "--version"); err == nil && out != "" {
			return strings.Split(out, "\n")[0]
		}
		return "gotatun"
	}
	if _, err := exec.LookPath("wireguard-go"); err == nil {
		return "wireguard-go"
	}
	return "kernel"
}

func (s *Service) readRuntimeStatus(ctx context.Context) proto.WireGuardStatus {
	st := proto.WireGuardStatus{
		Interface: s.iface,
		Busy:      s.operation.Load() != 0,
	}

	st.Installed = isInstalled()
	if !st.Installed {
		st.State = "notInstalled"
		return st
	}

	st.Backend = detectBackend(ctx)

	if rawBytes, err := os.ReadFile(s.configPath); err == nil {
		parsed := parseWireGuardConfig(string(rawBytes))
		st.Address = parsed.address
		st.PeerPublicKey = parsed.peerPublicKey
		st.ConfiguredEndpoint = parsed.endpoint
		st.AllowedIPs = parsed.allowedIPs
		st.PersistentKeepalive = parsed.persistentKeepalive
		st.PublicKey = derivePublicKey(ctx, parsed.privateKey)
		st.Configured = parsed.privateKey != "" && parsed.address != "" && parsed.peerPublicKey != "" && !parsed.hasPlaceholder
	}

	if out, err := runCmd(ctx, "systemctl", "is-enabled", wgServiceUnit); err == nil {
		st.Enabled = strings.HasPrefix(out, "enabled")
	}
	if out, err := runCmd(ctx, "systemctl", "is-active", ddnsTimerUnit); err == nil && out == "active" {
		st.DdnsTimerActive = true
	}

	// Query live interface via `wg show <iface> dump`
	if dump, err := runCmd(ctx, "wg", "show", s.iface, "dump"); err == nil && dump != "" {
		st.Running = true
		lines := strings.Split(dump, "\n")
		if len(lines) >= 1 {
			// interface line: private-key public-key listen-port fwmark
			fields := strings.Split(lines[0], "\t")
			if len(fields) >= 2 && fields[1] != "(none)" && fields[1] != "" {
				st.PublicKey = fields[1]
			}
		}
		if len(lines) >= 2 {
			// peer line: public-key preshared-key endpoint allowed-ips latest-handshake transfer-rx transfer-tx persistent-keepalive
			fields := strings.Split(lines[1], "\t")
			if len(fields) >= 8 {
				if fields[0] != "" {
					st.PeerPublicKey = fields[0]
				}
				if fields[2] != "(none)" {
					st.ResolvedEndpoint = fields[2]
				}
				if fields[3] != "(none)" {
					st.AllowedIPs = fields[3]
				}
				if hs, err := strconv.ParseInt(fields[4], 10, 64); err == nil {
					st.LatestHandshake = hs
				}
				if rx, err := strconv.ParseUint(fields[5], 10, 64); err == nil {
					st.TransferRx = rx
				}
				if tx, err := strconv.ParseUint(fields[6], 10, 64); err == nil {
					st.TransferTx = tx
				}
				if fields[7] != "off" {
					if ka, err := strconv.Atoi(fields[7]); err == nil {
						st.PersistentKeepalive = ka
					}
				}
			}
		}

		// Prefer actual live IP from `ip -o -4 addr show dev wg0`
		if ipOut, err := runCmd(ctx, "ip", "-o", "-4", "addr", "show", "dev", s.iface); err == nil && ipOut != "" {
			parts := strings.Fields(ipOut)
			for i, p := range parts {
				if p == "inet" && i+1 < len(parts) {
					st.Address = parts[i+1]
					break
				}
			}
		}
	}

	switch {
	case st.Running:
		st.State = "connected"
	case !st.Configured:
		st.State = "notConfigured"
	default:
		st.State = "stopped"
	}

	return st
}

func (s *Service) mutate(c *gin.Context, run func(context.Context) error) {
	var rsp proto.Response
	if !s.operation.CompareAndSwap(0, 1) {
		rsp.ErrRsp(c, -1, "busy")
		return
	}
	defer s.operation.Store(0)

	ctx, cancel := context.WithTimeout(context.WithoutCancel(c.Request.Context()), 45*time.Second)
	defer cancel()

	if err := run(ctx); err != nil {
		rsp.ErrRsp(c, -1, err.Error())
		return
	}
	rsp.OkRsp(c)
}

func (s *Service) GetStatus(c *gin.Context) {
	var rsp proto.Response
	ctx, cancel := context.WithTimeout(c.Request.Context(), 5*time.Second)
	defer cancel()
	rsp.OkRspWithData(c, s.readRuntimeStatus(ctx))
}

func (s *Service) GetConfig(c *gin.Context) {
	var rsp proto.Response
	raw, err := os.ReadFile(s.configPath)
	if err != nil {
		if errors.Is(err, os.ErrNotExist) {
			rsp.OkRspWithData(c, proto.WireGuardConfigRsp{Config: ""})
			return
		}
		rsp.ErrRsp(c, -1, "readConfigFailed")
		return
	}
	rsp.OkRspWithData(c, proto.WireGuardConfigRsp{Config: string(raw)})
}

func (s *Service) SetConfig(c *gin.Context) {
	var req proto.WireGuardConfigReq
	var rsp proto.Response
	c.Request.Body = http.MaxBytesReader(c.Writer, c.Request.Body, maxConfigBytes)
	if err := c.ShouldBindJSON(&req); err != nil {
		rsp.ErrRsp(c, -1, "invalidConfig")
		return
	}

	normalized := strings.ReplaceAll(req.Config, "\r\n", "\n")
	if !strings.HasSuffix(normalized, "\n") {
		normalized += "\n"
	}
	if err := validateWireGuardConfig(normalized); err != nil {
		rsp.ErrRsp(c, -1, err.Error())
		return
	}
	normalized = ensureFwMarkForDefaultRoute(normalized)

	s.mutate(c, func(ctx context.Context) error {
		dir := filepath.Dir(s.configPath)
		if err := os.MkdirAll(dir, 0o700); err != nil {
			return errors.New("writeConfigFailed")
		}
		tmpFile, err := os.CreateTemp(dir, ".wg0.conf.*.tmp")
		if err != nil {
			return errors.New("writeConfigFailed")
		}
		tmpPath := tmpFile.Name()
		defer os.Remove(tmpPath)

		if err := tmpFile.Chmod(0o600); err != nil {
			tmpFile.Close()
			return errors.New("writeConfigFailed")
		}
		if _, err := tmpFile.WriteString(normalized); err != nil {
			tmpFile.Close()
			return errors.New("writeConfigFailed")
		}
		if err := tmpFile.Sync(); err != nil {
			tmpFile.Close()
			return errors.New("writeConfigFailed")
		}
		if err := tmpFile.Close(); err != nil {
			return errors.New("writeConfigFailed")
		}
		if err := os.Rename(tmpPath, s.configPath); err != nil {
			return errors.New("writeConfigFailed")
		}

		if req.Restart {
			wasRunning := false
			if _, err := runCmd(ctx, "wg", "show", s.iface); err == nil {
				wasRunning = true
			}
			if wasRunning {
				if out, err := runCmd(ctx, "systemctl", "restart", wgServiceUnit); err != nil {
					return fmt.Errorf("restartFailed: %s", out)
				}
			}
		}
		return nil
	})
}

func (s *Service) Start(c *gin.Context) {
	s.mutate(c, func(ctx context.Context) error {
		if !isInstalled() {
			return errors.New("notInstalled")
		}
		raw, err := os.ReadFile(s.configPath)
		if err != nil {
			return errors.New("notConfigured")
		}
		if err := validateWireGuardConfig(string(raw)); err != nil {
			return err
		}
		if out, err := runCmd(ctx, "systemctl", "enable", "--now", wgServiceUnit); err != nil {
			return fmt.Errorf("startFailed: %s", out)
		}
		_, _ = runCmd(ctx, "systemctl", "enable", "--now", ddnsTimerUnit)
		return nil
	})
}

func (s *Service) Stop(c *gin.Context) {
	s.mutate(c, func(ctx context.Context) error {
		_, _ = runCmd(ctx, "systemctl", "disable", "--now", ddnsTimerUnit)
		if out, err := runCmd(ctx, "systemctl", "disable", "--now", wgServiceUnit); err != nil {
			return fmt.Errorf("stopFailed: %s", out)
		}
		return nil
	})
}

func (s *Service) Restart(c *gin.Context) {
	s.mutate(c, func(ctx context.Context) error {
		if !isInstalled() {
			return errors.New("notInstalled")
		}
		if out, err := runCmd(ctx, "systemctl", "restart", wgServiceUnit); err != nil {
			return fmt.Errorf("restartFailed: %s", out)
		}
		return nil
	})
}

func (s *Service) ReresolveDNS(c *gin.Context) {
	s.mutate(c, func(ctx context.Context) error {
		raw, err := os.ReadFile(s.configPath)
		if err != nil {
			return errors.New("notConfigured")
		}
		cfg := parseWireGuardConfig(string(raw))
		if cfg.peerPublicKey == "" || cfg.endpoint == "" {
			return errors.New("missingEndpoint")
		}
		if out, err := runCmd(ctx, "wg", "set", s.iface, "peer", cfg.peerPublicKey, "endpoint", cfg.endpoint); err != nil {
			return fmt.Errorf("reresolveFailed: %s", out)
		}
		return nil
	})
}
