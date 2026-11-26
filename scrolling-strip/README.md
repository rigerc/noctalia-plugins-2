# Scrolling Strip

A compact bar widget that shows one segment per open window on the focused workspace. The active window's segment is longer and highlighted — click any segment to focus that window, or scroll over the strip to cycle focus.

## Plugin

| Field | Value |
| --- | --- |
| ID | `local/scrolling-strip` |
| Entries | Bar widget: `strip`; service: `service`; attached menu: `menu` |

## Requirements

None required. The service detects your compositor automatically: `hyprctl` on Hyprland, `niri msg` on Niri. Install `socat` for instant event-driven updates on Hyprland — without it the strip still stays current via the poll fallback (`poll_interval_ms`).

## Usage

Add the widget to the bar from the Add-widget picker (visible once the plugin is enabled). Then:

- Click a segment to focus that window.
- Click the gaps between segments (or scroll over the widget) to cycle focus across the strip.
- Right-click the widget to open its context menu. From there you can open the plugin settings or force an immediate refresh.

## Settings

| Setting | Type | Default | Description |
| --- | --- | --- | --- |
| `enable_workspaces` | `bool` | `true` | When off, window tracking stops and the strip hides completely. |
| `max_window_dots` | `int` | `8` | Maximum number of windows shown as individual segments. Extra windows appear as a +N counter. |
| `poll_interval_ms` | `int` | `500` | How often to re-check the window list as a fallback. Live compositor events arrive instantly; this covers any gaps. |
| `segment_style` | `select` | `pill` | Corner style for all segments: pill, rounded, or square. |
| `inactive_length` | `int` | `8` | Width of each inactive (unfocused) window segment in pixels. |
| `active_length` | `int` | `24` | Width of the focused window's segment in pixels. Larger values make the active window stand out more. |
| `segment_thickness` | `int` | `4` | Height of every segment in pixels. |
| `segment_gap` | `int` | `4` | Space between adjacent segments in pixels. |
| `show_overflow` | `bool` | `true` | Show a +N count when there are more windows than available segments. |
| `color_mode` | `select` | `theme` | Follow the active Noctalia palette or use custom colors for all segments. |
| `active_color` | `color` | `#89B4FA` | Custom color for the focused window segment. |
| `inactive_color` | `color` | `#6C7086` | Custom color for unfocused window segments. |
| `overflow_color` | `color` | `#A6ADC8` | Color of the +N overflow counter. |
| `background_style` | `select` | `transparent` | Background style for the area behind the strip: transparent, subtle theme tint, or custom color. |
| `background_color` | `color` | `#313244` | Custom strip background color. |
| `animations_enabled` | `bool` | `true` | Animate segment size changes when focus moves, and crossfade the title when it changes. |
| `animation_style` | `select` | `resize` | How focus changes look: segments resize, fade in opacity, or both at once. |
| `animation_duration_ms` | `int` | `180` | Duration of focus transitions and title crossfades. Also controls add/remove animations. |
| `animation_easing` | `select` | `ease_out` | Motion curve for focus transitions: linear, ease-out, ease-in, ease-in-out, or back-out (overshoot). |
| `strip_alignment` | `select` | `middle` | Vertical position of the strip within the bar: top, middle, or bottom. Use the offset below to fine-tune. |
| `strip_align_offset` | `int` | `8` | Distance from the top or bottom edge when top/bottom alignment is selected. Has no effect when the title is visible — it fills this space automatically. |
| `show_focused_title` | `bool` | `false` | Display the focused window name beside the strip. |
| `focused_title_position` | `select` | `left` | Whether the title appears to the left or right of the strip. On vertical bars, left means above and right means below. |
| `focused_title_max_width` | `int` | `160` | Width reserved for the title area in pixels. Long titles truncate or scroll to fit; the strip never shifts. |
| `focused_title_font_size` | `int` | `11` | Font size of the focused window name. |
| `focused_title_bold` | `bool` | `false` | Render the focused window name in bold. |
| `focused_title_color_mode` | `select` | `theme` | Follow the active Noctalia palette or use a custom color for the title. |
| `focused_title_color` | `color` | `#CDD6F4` | Custom color for the focused window name. |
| `highlight_hovered_window` | `bool` | `true` | Tint an unfocused segment with the active color at reduced opacity when you hover over it. |
| `preview_hovered_title` | `bool` | `false` | Temporarily show the hovered window's name in the title area. Moving away restores the focused title. |
| `strip_scale` | `double` | `1.0` | Uniformly scale the entire strip — lengths, thickness, gaps, and padding together. Individual size settings remain as base values. |
| `focused_title_scale` | `double` | `1.0` | Scale the title text and icon size together, without affecting the strip or its reserved slot width. |
| `show_focused_icon` | `bool` | `false` | Show the focused app's icon next to the window title. |
| `focused_icon_position` | `select` | `left` | Place the icon to the left or right of the title text. |
| `focused_icon_size` | `int` | `14` | Size of the app icon next to the title, before title scale is applied. |
| `scroll_direction_inverted` | `bool` | `false` | Swap the scroll direction for cycling focus. Enable if your scroll wheel moves focus the wrong way. |
| `show_segment_tooltips` | `bool` | `true` | Show the hovered window's title (and optionally app name) as a tooltip. |
| `tooltip_format` | `select` | `title` | What to show in the hover tooltip: title only, app — title, or title (app). |
| `show_urgent` | `bool` | `true` | Highlight windows requesting your attention with a distinct color. |
| `urgent_blink` | `bool` | `true` | Animate urgent segments with a slow blink to draw attention. |
| `urgent_color` | `color` | `#F38BA8` | Color for urgent window segments. Only visible when segment colors are set to Custom. |
| `mark_floating` | `select` | `none` | How to visually distinguish floating (non-tiled) windows: none, border outline, or dimmed opacity. |
| `active_softness` | `int` | `0` | Add a soft glow behind the focused segment. 0 disables it; higher values increase the spread. |
| `active_glow_color` | `color` | `#89B4FA80` | Color of the glow behind the focused segment. Visible only when Active segment glow is greater than 0. |
| `hover_grow_px` | `int` | `2` | How many pixels an unfocused segment grows when hovered. Set to 0 to disable. |
| `segment_content` | `select` | `bar` | What to render inside each segment: a classic bar, an app icon, or an icon above a bar. |
| `segment_icon_size` | `int` | `14` | Size of app icons inside segments, before strip scale is applied. |
| `title_overflow` | `select` | `truncate` | How to handle a focused title that is wider than the reserved slot: truncate or scroll (marquee). |
| `marquee_speed_cps` | `int` | `6` | How fast the title scrolls in marquee mode. Pauses briefly at each end before reversing. |
| `animate_add_remove` | `bool` | `true` | New segments expand and fade in; closed segments collapse and fade out. |
| `animation_stagger_ms` | `int` | `0` | Delay per segment based on distance from the newly focused one, creating a cascade effect. 0 = all segments animate in sync. |

Appearance settings are shared across all instances of the plugin. Custom color pickers appear only when their corresponding custom mode is selected. Size settings are base values — effective size is `base × scale`. The title slot width (`focused_title_max_width`) is not scaled, so hover previews and icons never shift the strip.

## Behavior

- Hovering an unfocused segment highlights it with the active color at reduced opacity without changing its length, avoiding strip reflow.
- With `preview_hovered_title` on, the hovered window's title (and icon, when enabled) temporarily replaces the focused title; moving away restores it.
- Clicking a highlighted segment focuses the corresponding window.
- Title changes use a crossfade: the current title fades out, swaps at zero opacity, then fades back in. This covers focus changes, hover preview, in-place title edits, and app-icon changes. Rapid changes coalesce; with animations off, titles update immediately.

## IPC

```sh
noctalia msg panel-toggle local/scrolling-strip:menu
noctalia msg plugin local/scrolling-strip:service all dump
noctalia msg plugin local/scrolling-strip:service all refresh
noctalia msg plugin local/scrolling-strip:service all focus <window-id>
```

Bar widget instances are addressed per output, e.g.:

```sh
noctalia msg plugin local/scrolling-strip:strip HDMI-A-2 dump
```

## Notes

- Real-time updates come from the compositor event stream (Hyprland socket via `socat`, Niri `event-stream` directly). The periodic poll covers stream gaps and catches focus switches within `poll_interval_ms` regardless.
- Right-click context menus in Noctalia are only natively supported inside panels. The right-click surface is therefore a compact attached panel styled and positioned as a context menu.
- The strip tracks the focused workspace. On Hyprland it falls back to the active workspace when nothing is focused. Multi-output filtering is not implemented.
- Rename `local/scrolling-strip` to your `author/plugin` before submitting to community-plugins.
