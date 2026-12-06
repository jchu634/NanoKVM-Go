#pragma once

#include <atomic>
#include <cstdint>
#include <functional>
#include <memory>
#include <mutex>
#include <string>

#include <lvgl.h>

#include "ui/bcona.hpp"
#include "ui/scona.hpp"
#include "ui/subpage_base.hpp"

namespace ui
{

class HoldConfirmBehavior;

struct WireGuardSnapshot {
	bool installed = false;
	bool configured = false;
	bool running = false;
	std::string ip;
	int64_t latest_handshake = 0;

	bool operator==(const WireGuardSnapshot &other) const = default;
};

class WireGuardPage : public SubPageBase {
    public:
	WireGuardPage();
	~WireGuardPage() override;

	void destroy() override;
	void on_enter() override;
	void on_pause() override;
	void on_exit() override;

	std::function<void(bool)> on_active_changed;

    protected:
	void build_content() override;
	void on_subpage_destroy() override;

    private:
	enum class ButtonRole : uint8_t {
		None,
		Start,
		Stop,
	};

	static constexpr uint32_t POLL_VISIBLE_MS = 2000;
	static constexpr uint32_t POLL_IDLE_MS = 5000;
	static constexpr uint32_t STOP_HOLD_DURATION_MS = 2000;
	static constexpr uint32_t STOP_HOLD_FILL_COLOR = 0xFB2C36;
	static constexpr uint32_t START_ACCENT_COLOR = 0x00C950;

	lv_obj_t *_info_group = nullptr;
	SConA *_status_row = nullptr;
	SConA *_ip_row = nullptr;
	BConA *_action_btn = nullptr;
	std::unique_ptr<HoldConfirmBehavior> _hold_behavior;
	ButtonRole _button_role = ButtonRole::None;
	lv_timer_t *_poll_timer = nullptr;

	bool _page_visible = false;
	bool _last_reported_active = false;
	bool _has_reported_active = false;

	std::shared_ptr<std::atomic<bool>> _alive;
	std::mutex _state_mu;
	WireGuardSnapshot _snapshot;
	bool _snapshot_dirty = false;
	bool _poll_in_flight = false;
	bool _action_in_flight = false;
	bool _action_pending = false;
	bool _action_failed = false;

	void start_async_poll();
	void start_async_action(bool turn_on);
	void render();
	void apply_button_role(ButtonRole role);
	static void poll_timer_cb(lv_timer_t *timer);
	static WireGuardSnapshot probe_wireguard(bool detailed = true);
	static bool run_wireguard_action(bool turn_on);
};

} // namespace ui
