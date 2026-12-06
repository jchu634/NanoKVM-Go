package proto

type WireGuardStatus struct {
	State               string `json:"state"`
	Installed           bool   `json:"installed"`
	Configured          bool   `json:"configured"`
	Running             bool   `json:"running"`
	Enabled             bool   `json:"enabled"`
	Busy                bool   `json:"busy"`
	Interface           string `json:"interface"`
	Backend             string `json:"backend"`
	Address             string `json:"address"`
	PublicKey           string `json:"publicKey"`
	PeerPublicKey       string `json:"peerPublicKey"`
	ConfiguredEndpoint  string `json:"configuredEndpoint"`
	ResolvedEndpoint    string `json:"resolvedEndpoint"`
	AllowedIPs          string `json:"allowedIps"`
	LatestHandshake     int64  `json:"latestHandshake"`
	TransferRx          uint64 `json:"transferRx"`
	TransferTx          uint64 `json:"transferTx"`
	PersistentKeepalive int    `json:"persistentKeepalive"`
	DdnsTimerActive     bool   `json:"ddnsTimerActive"`
	Error               string `json:"error"`
}

type WireGuardConfigRsp struct {
	Config string `json:"config"`
}

type WireGuardConfigReq struct {
	Config  string `json:"config"`
	Restart bool   `json:"restart"`
}
