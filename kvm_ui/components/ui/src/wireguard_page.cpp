#include "ui/wireguard_page.hpp"

#include <arpa/inet.h>
#include <cstdio>
#include <cstdlib>
#include <ctime>
#include <fstream>
#include <ifaddrs.h>
#include <net/if.h>
#include <netinet/in.h>
#include <sstream>
#include <thread>

#include "ui/hold_confirm_behavior.hpp"

extern "C" {
LV_IMAGE_DECLARE(settings_wireguard);
}

namespace ui
{
namespace
{

constexpr char kConfigPath[] = "/etc/wireguard/wg0.conf";
constexpr char kStatusKey[] = "Status:";
constexpr char kIpKey[] = "IP:";
constexpr char kStartText[] = "Start";
constexpr char kStopText[] = "Stop";
constexpr char kKeepText[] = "Keep";

bool valid_obj(lv_obj_t *obj)
{
	return obj != nullptr && lv_obj_is_valid(obj);
}

std::string run_capture(const char *cmd)
{
	FILE *pipe = popen(cmd, "r");
	if (pipe == nullptr) {
		return {};
	}
	std::string out;
	char buf[256];
	while (fgets(buf, sizeof(buf), pipe) != nullptr) {
		out += buf;
	}
	pclose(pipe);
	while (!out.empty() && (out.back() == '\n' || out.back() == '\r' ||
				out.back() == ' ' || out.back() == '\t')) {
		out.pop_back();
	}
	return out;
}

bool file_is_executable(const char *path)
{
	std::ifstream f(path);
	return f.good();
}

std::string read_interface_ipv4(const char *ifname)
{
	ifaddrs *raw = nullptr;
	if (::getifaddrs(&raw) != 0) {
		return {};
	}
	std::string result;
	for (const ifaddrs *ifa = raw; ifa != nullptr; ifa = ifa->ifa_next) {
		if (ifa->ifa_name == nullptr || ifa->ifa_addr == nullptr ||
		    ifa->ifa_addr->sa_family != AF_INET ||
		    std::string_view(ifa->ifa_name) != ifname) {
			continue;
		}
		char buf[INET_ADDRSTRLEN] {};
		const auto *addr =
			reinterpret_cast<const sockaddr_in *>(ifa->ifa_addr);
		if (::inet_ntop(AF_INET, &addr->sin_addr, buf, sizeof(buf)) !=
		    nullptr) {
			result = buf;
			break;
		}
	}
	::freeifaddrs(raw);
	return result;
}

std::string trim_copy(const std::string &s)
{
	const auto first = s.find_first_not_of(" \t\r\n");
	if (first == std::string::npos) {
		return {};
	}
	const auto last = s.find_last_not_of(" \t\r\n");
	return s.substr(first, last - first + 1);
}

bool has_valid_config(std::string *out_address)
{
	std::ifstream in(kConfigPath);
	if (!in.is_open()) {
		return false;
	}
	bool has_priv = false;
	bool has_addr = false;
	bool has_peer_pk = false;
	bool has_placeholder = false;
	std::string section;
	std::string line;
	while (std::getline(in, line)) {
		const auto hash = line.find('#');
		if (hash != std::string::npos) {
			line.resize(hash);
		}
		line = trim_copy(line);
		if (line.empty()) {
			continue;
		}
		if (line.front() == '[' && line.back() == ']') {
			section = trim_copy(line.substr(1, line.size() - 2));
			continue;
		}
		const auto eq = line.find('=');
		if (eq == std::string::npos) {
			continue;
		}
		const std::string key = trim_copy(line.substr(0, eq));
		const std::string val = trim_copy(line.substr(eq + 1));
		if (val.find("REPLACE_ME") != std::string::npos) {
			has_placeholder = true;
		}
		if (section == "Interface") {
			if (key == "PrivateKey" && !val.empty()) {
				has_priv = true;
			} else if (key == "Address" && !val.empty()) {
				has_addr = true;
				if (out_address != nullptr &&
				    out_address->empty()) {
					auto slash = val.find('/');
					auto comma = val.find(',');
					auto cut = std::min(slash, comma);
					*out_address = cut == std::string::npos ?
							       val :
							       val.substr(0, cut);
				}
			}
		} else if (section == "Peer") {
			if (key == "PublicKey" && !val.empty()) {
				has_peer_pk = true;
			}
		}
	}
	return has_priv && has_addr && has_peer_pk && !has_placeholder;
}

std::string format_handshake_short(int64_t ts)
{
	if (ts <= 0) {
		return {};
	}
	const int64_t now = static_cast<int64_t>(std::time(nullptr));
	int64_t diff = now - ts;
	if (diff < 0) {
		diff = 0;
	}
	if (diff < 60) {
		return std::to_string(diff) + "s";
	}
	if (diff < 3600) {
		return std::to_string(diff / 60) + "m";
	}
	return std::to_string(diff / 3600) + "h";
}

} // namespace

WireGuardPage::WireGuardPage()
	: SubPageBase(PageType::SUBPAGE_WIREGUARD, "WireGuard", 0)
	, _alive(std::make_shared<std::atomic<bool>>(true))
{
}

WireGuardPage::~WireGuardPage()
{
	if (_alive) {
		_alive->store(false);
	}
	destroy();
}

void WireGuardPage::build_content()
{
	constexpr int32_t title_top_margin = 12;
	constexpr int32_t info_bottom_margin = 4;
	constexpr int32_t action_top = HEIGHT - title_top_margin - BConA::HEIGHT;
	constexpr int32_t action_top_margin = action_top - title_top_margin -
					      BConA::HEIGHT -
					      2 * SConA::HEIGHT -
					      info_bottom_margin;
	constexpr int32_t action_padding_right = 17;

	_info_group = lv_obj_create(_scroll_content);
	lv_obj_set_width(_info_group, SConA::WIDTH);
	lv_obj_set_height(_info_group, LV_SIZE_CONTENT);
	lv_obj_set_style_bg_opa(_info_group, LV_OPA_TRANSP, 0);
	lv_obj_set_style_border_width(_info_group, 0, 0);
	lv_obj_set_style_pad_all(_info_group, 0, 0);
	lv_obj_set_flex_flow(_info_group, LV_FLEX_FLOW_COLUMN);
	lv_obj_set_style_pad_row(_info_group, 0, 0);
	lv_obj_clear_flag(_info_group, LV_OBJ_FLAG_SCROLLABLE);

	auto status_row =
		std::make_unique<SConA>(_info_group, "", SConA::TextAlign::LEFT);
	_status_row = status_row.get();
	status_row->create();
	_components.push_back(std::move(status_row));

	auto ip_row =
		std::make_unique<SConA>(_info_group, "", SConA::TextAlign::LEFT);
	_ip_row = ip_row.get();
	ip_row->create();
	lv_obj_set_style_margin_bottom(ip_row->get_obj(), info_bottom_margin, 0);
	_components.push_back(std::move(ip_row));

	auto action = std::make_unique<BConA>(_scroll_content, kStartText,
					      START_ACCENT_COLOR);
	_action_btn = action.get();
	action->create();
	lv_obj_set_style_margin_top(action->get_obj(), action_top_margin, 0);
	lv_obj_set_style_pad_right(action->get_obj(), action_padding_right, 0);
	action->set_left_image(&settings_wireguard);
	_components.push_back(std::move(action));

	_poll_timer = lv_timer_create(poll_timer_cb, POLL_IDLE_MS, this);
	render();
	start_async_poll();
}

void WireGuardPage::on_enter()
{
	_page_visible = true;
	if (_poll_timer != nullptr) {
		lv_timer_set_period(_poll_timer, POLL_VISIBLE_MS);
	}
	render();
	start_async_poll();
}

void WireGuardPage::on_pause()
{
	_page_visible = false;
	if (_hold_behavior != nullptr) {
		_hold_behavior->cancel();
	}
	if (_poll_timer != nullptr) {
		lv_timer_set_period(_poll_timer, POLL_IDLE_MS);
	}
	set_back_navigation_available(true);
}

void WireGuardPage::on_exit()
{
	_page_visible = false;
	if (_hold_behavior != nullptr) {
		_hold_behavior->cancel();
	}
	if (_poll_timer != nullptr) {
		lv_timer_set_period(_poll_timer, POLL_IDLE_MS);
	}
	set_back_navigation_available(true);
}

void WireGuardPage::destroy()
{
	if (_alive) {
		_alive->store(false);
	}
	if (_poll_timer != nullptr) {
		lv_timer_delete(_poll_timer);
		_poll_timer = nullptr;
	}
	_hold_behavior.reset();
	_button_role = ButtonRole::None;
	on_active_changed = nullptr;
	SubPageBase::destroy();
}

void WireGuardPage::on_subpage_destroy()
{
	_info_group = nullptr;
	_status_row = nullptr;
	_ip_row = nullptr;
	_action_btn = nullptr;
	_page_visible = false;
}

void WireGuardPage::poll_timer_cb(lv_timer_t *timer)
{
	auto *self = static_cast<WireGuardPage *>(lv_timer_get_user_data(timer));
	if (self == nullptr || !self->is_created()) {
		return;
	}

	bool needs_render = false;
	bool active_now = false;
	{
		std::lock_guard<std::mutex> lock(self->_state_mu);
		if (self->_snapshot_dirty) {
			self->_snapshot_dirty = false;
			needs_render = true;
		}
		active_now = self->_snapshot.running;
	}

	if (!self->_has_reported_active ||
	    self->_last_reported_active != active_now) {
		self->_has_reported_active = true;
		self->_last_reported_active = active_now;
		if (self->on_active_changed) {
			self->on_active_changed(active_now);
		}
	}

	if (needs_render) {
		self->render();
	}

	self->start_async_poll();
}

void WireGuardPage::start_async_poll()
{
	if (!_page_visible) {
		const bool running_now = (::if_nametoindex("wg0") != 0);
		std::lock_guard<std::mutex> lock(_state_mu);
		if (_action_in_flight) {
			return;
		}
		if (_snapshot.running != running_now) {
			_snapshot.running = running_now;
			_snapshot_dirty = true;
		}
		return;
	}

	{
		std::lock_guard<std::mutex> lock(_state_mu);
		if (_poll_in_flight || _action_in_flight) {
			return;
		}
		_poll_in_flight = true;
	}

	auto alive = _alive;
	std::thread([this, alive]() {
		WireGuardSnapshot snap = probe_wireguard(true);
		if (!alive->load()) {
			return;
		}
		std::lock_guard<std::mutex> lock(_state_mu);
		if (snap != _snapshot) {
			_snapshot = std::move(snap);
			_snapshot_dirty = true;
		}
		_poll_in_flight = false;
	}).detach();
}

void WireGuardPage::start_async_action(bool turn_on)
{
	{
		std::lock_guard<std::mutex> lock(_state_mu);
		if (_action_in_flight) {
			return;
		}
		_action_in_flight = true;
		_action_pending = true;
		_action_failed = false;
	}
	render();

	auto alive = _alive;
	std::thread([this, alive, turn_on]() {
		const bool ok = run_wireguard_action(turn_on);
		WireGuardSnapshot snap = probe_wireguard();
		if (!alive->load()) {
			return;
		}
		std::lock_guard<std::mutex> lock(_state_mu);
		_snapshot = std::move(snap);
		_action_failed = !ok;
		_action_pending = false;
		_action_in_flight = false;
		_snapshot_dirty = true;
	}).detach();
}

void WireGuardPage::apply_button_role(ButtonRole role)
{
	if (role == _button_role) {
		return;
	}
	if (_hold_behavior != nullptr) {
		_hold_behavior->cancel();
		_hold_behavior.reset();
	}
	_button_role = role;

	if (_action_btn == nullptr) {
		return;
	}

	if (role == ButtonRole::Start) {
		_action_btn->set_text(kStartText);
		_action_btn->set_color(START_ACCENT_COLOR);
		_action_btn->set_state(BConA::State::DEFAULT);
		_action_btn->on_click([this](BConA *) {
			if (_action_pending) {
				return;
			}
			start_async_action(true);
		});
		return;
	}

	if (role == ButtonRole::Stop) {
		_action_btn->on_click(nullptr);
		_action_btn->set_text(kStopText);
		_action_btn->set_color(START_ACCENT_COLOR);
		_action_btn->set_state(BConA::State::ACTIVE);
		_hold_behavior = std::make_unique<HoldConfirmBehavior>(
			*_action_btn,
			HoldConfirmConfig {
				.duration_ms = STOP_HOLD_DURATION_MS,
				.fill_color = STOP_HOLD_FILL_COLOR,
				.idle_text = kStopText,
				.holding_text = kKeepText,
			});
		_hold_behavior->on_confirm([this]() {
			if (_action_pending) {
				return;
			}
			start_async_action(false);
		});
	}
}

void WireGuardPage::render()
{
	if (!is_created()) {
		return;
	}

	WireGuardSnapshot snap;
	bool pending = false;
	bool failed = false;
	{
		std::lock_guard<std::mutex> lock(_state_mu);
		snap = _snapshot;
		pending = _action_pending;
		failed = _action_failed;
	}

	std::string status_val;
	std::string ip_val = "--";
	if (!snap.installed) {
		status_val = "No WG";
	} else if (snap.running) {
		const std::string hs =
			format_handshake_short(snap.latest_handshake);
		status_val = hs.empty() ? "UP" : ("UP " + hs);
		if (!snap.ip.empty()) {
			ip_val = snap.ip;
		}
	} else if (!snap.configured) {
		status_val = "No cfg";
	} else if (failed) {
		status_val = "Error";
	} else {
		status_val = "OFF";
	}

	if (_status_row != nullptr) {
		_status_row->set_dual_text(kStatusKey, status_val.c_str());
	}
	if (_ip_row != nullptr) {
		_ip_row->set_dual_text(kIpKey, ip_val.c_str());
	}

	if (_action_btn != nullptr) {
		apply_button_role(snap.running ? ButtonRole::Stop :
						 ButtonRole::Start);
		lv_obj_t *btn_obj = _action_btn->get_obj();
		const bool can_interact =
			!pending && snap.installed &&
			(snap.running || snap.configured);
		if (pending && _hold_behavior != nullptr) {
			_hold_behavior->cancel();
		}
		if (pending) {
			_action_btn->set_pending_timeout_enabled(false);
			_action_btn->set_pending(true);
		} else {
			_action_btn->set_pending(false);
			_action_btn->set_pending_timeout_enabled(true);
		}
		if (valid_obj(btn_obj)) {
			if (can_interact) {
				lv_obj_add_flag(btn_obj, LV_OBJ_FLAG_CLICKABLE);
			} else {
				lv_obj_clear_flag(btn_obj,
						  LV_OBJ_FLAG_CLICKABLE);
			}
		}
	}

	set_back_navigation_available(!pending);
}

WireGuardSnapshot WireGuardPage::probe_wireguard(bool detailed)
{
	WireGuardSnapshot snap;
	snap.installed = file_is_executable("/usr/bin/wg") &&
			 (file_is_executable("/usr/local/bin/gotatun") ||
			  file_is_executable("/usr/bin/wireguard-go"));
	if (!snap.installed) {
		return snap;
	}

	std::string cfg_ip;
	snap.configured = has_valid_config(&cfg_ip);

	const bool iface_up = (::if_nametoindex("wg0") != 0);
	if (!iface_up) {
		snap.running = false;
		snap.ip = "--";
		return snap;
	}

	snap.running = true;
	if (detailed) {
		const std::string dump =
			run_capture("wg show wg0 dump 2>/dev/null");
		if (dump.empty()) {
			snap.running = false;
			snap.ip = "--";
			return snap;
		}
		std::istringstream ss(dump);
		std::string line;
		if (std::getline(ss, line) && std::getline(ss, line)) {
			// peer line: pk \t psk \t ep \t allowed \t hs \t rx \t tx \t ka
			std::istringstream fields(line);
			std::string f;
			int idx = 0;
			while (std::getline(fields, f, '\t')) {
				if (idx == 4) {
					snap.latest_handshake =
						std::strtoll(f.c_str(), nullptr,
							     10);
					break;
				}
				++idx;
			}
		}
	}

	const std::string live_ip = read_interface_ipv4("wg0");
	snap.ip = !live_ip.empty() ? live_ip : cfg_ip;
	return snap;
}

bool WireGuardPage::run_wireguard_action(bool turn_on)
{
	if (turn_on) {
		const int rc = std::system(
			"systemctl enable --now wg-quick@wg0.service >/dev/null 2>&1");
		(void)std::system(
			"systemctl enable --now wg-reresolve-dns@wg0.timer >/dev/null 2>&1");
		return rc == 0;
	}
	(void)std::system(
		"systemctl disable --now wg-reresolve-dns@wg0.timer >/dev/null 2>&1");
	const int rc = std::system(
		"systemctl disable --now wg-quick@wg0.service >/dev/null 2>&1");
	return rc == 0;
}

} // namespace ui
