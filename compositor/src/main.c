#define _GNU_SOURCE
#include <libgen.h>
#include <limits.h>
#include <signal.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
#include <wayland-server-core.h>
#include <wlr/backend.h>
#include <wlr/backend/session.h>
#include <wlr/render/allocator.h>
#include <wlr/render/wlr_renderer.h>
#include <wlr/types/wlr_compositor.h>
#include <wlr/types/wlr_cursor.h>
#include <wlr/types/wlr_data_device.h>
#include <wlr/types/wlr_output.h>
#include <wlr/types/wlr_output_layout.h>
#include <wlr/types/wlr_scene.h>
#include <wlr/types/wlr_seat.h>
#include <wlr/types/wlr_subcompositor.h>
#include <wlr/types/wlr_xcursor_manager.h>
#include <wlr/types/wlr_xdg_decoration_v1.h>
#include <wlr/types/wlr_xdg_shell.h>
#include <wlr/util/log.h>
#include <xkbcommon/xkbcommon.h>

static const int gap = 8;
void palette_background(float out[4]);

struct server {
	struct wl_display *display;
	struct wlr_backend *backend;
	struct wlr_session *session;
	struct wlr_renderer *renderer;
	struct wlr_allocator *allocator;
	struct wlr_scene *scene;
	struct wlr_scene_rect *backdrop;
	struct wlr_scene_tree *window_layer;
	struct wlr_scene_output_layout *scene_layout;
	struct wlr_output_layout *layout;
	struct wlr_cursor *cursor;
	struct wlr_xcursor_manager *cursor_theme;
	struct wlr_seat *seat;
	struct wl_list windows;
	struct window *focused;
	const char *terminal;
	uint32_t modifier;
	struct wl_listener new_output, new_input, new_toplevel, new_popup, new_decoration, layout_change;
	struct wl_listener motion, motion_absolute, button, axis, frame, set_cursor, set_selection, focus_change;
};

struct window {
	struct wl_list link;
	struct server *server;
	struct wlr_xdg_toplevel *toplevel;
	struct wlr_scene_tree *tree;
	struct wlr_xdg_toplevel_decoration_v1 *decoration;
	struct wl_listener map, unmap, commit, destroy, maximize, fullscreen, decoration_mode, decoration_destroy;
};

struct output {
	struct server *server;
	struct wlr_output *handle;
	struct wl_listener frame, request_state, destroy;
};

struct keyboard {
	struct server *server;
	struct wlr_keyboard *handle;
	struct wl_listener modifiers, key, destroy;
};

struct popup {
	struct wlr_xdg_popup *handle;
	struct wl_listener commit, destroy;
};

static int stop(int number, void *data) {
	wl_display_terminate(data);
	return 0;
}

static void listen(struct wl_listener *listener, struct wl_signal *signal, wl_notify_func_t notify) {
	listener->notify = notify;
	wl_signal_add(signal, listener);
}

static void spawn(const char *command) {
	if (fork() != 0) {
		return;
	}
	setsid();
	signal(SIGCHLD, SIG_DFL);
	execl("/bin/sh", "sh", "-c", command, (char *)NULL);
	_exit(127);
}

static void focus(struct server *server, struct window *window) {
	struct window *previous = server->focused;
	if (previous == window) {
		return;
	}
	if (previous) {
		wlr_xdg_toplevel_set_activated(previous->toplevel, false);
	}
	server->focused = window;
	if (!window) {
		wlr_seat_keyboard_notify_clear_focus(server->seat);
		return;
	}
	wlr_xdg_toplevel_set_activated(window->toplevel, true);
	struct wlr_keyboard *keyboard = wlr_seat_get_keyboard(server->seat);
	if (keyboard) {
		wlr_seat_keyboard_notify_enter(server->seat, window->toplevel->base->surface, keyboard->keycodes,
			keyboard->num_keycodes, &keyboard->modifiers);
	}
}

static void place(struct window *window, int x, int y, int width, int height) {
	wlr_scene_node_set_position(&window->tree->node, x, y);
	wlr_xdg_toplevel_set_size(window->toplevel, width, height);
}

static void arrange(struct server *server) {
	struct wlr_box area;
	wlr_output_layout_get_box(server->layout, wlr_output_layout_get_center_output(server->layout), &area);
	wlr_scene_node_set_position(&server->backdrop->node, area.x, area.y);
	wlr_scene_rect_set_size(server->backdrop, area.width, area.height);
	int count = wl_list_length(&server->windows);
	if (count == 0 || area.width == 0) {
		return;
	}
	int height = area.height - 2 * gap;
	int main_width = count == 1 ? area.width - 2 * gap : (area.width - 3 * gap) / 2;
	int stack_x = area.x + 2 * gap + main_width;
	int stack_width = area.width - 3 * gap - main_width;
	int stack_height = count > 1 ? (height - (count - 2) * gap) / (count - 1) : 0;
	int index = 0;
	struct window *window;
	wl_list_for_each(window, &server->windows, link) {
		if (index == 0) {
			place(window, area.x + gap, area.y + gap, main_width, height);
		} else {
			place(window, stack_x, area.y + gap + (index - 1) * (stack_height + gap), stack_width, stack_height);
		}
		index++;
	}
}

static struct window *neighbor(struct window *window, int step) {
	struct wl_list *link = step > 0 ? window->link.next : window->link.prev;
	if (link == &window->server->windows) {
		link = step > 0 ? link->next : link->prev;
	}
	struct window *found = wl_container_of(link, found, link);
	return found;
}

static bool shortcut(struct server *server, xkb_keysym_t symbol, bool shift) {
	symbol = xkb_keysym_to_lower(symbol);
	if (symbol == XKB_KEY_Return) {
		spawn(server->terminal);
	} else if (symbol == XKB_KEY_e && shift) {
		wl_display_terminate(server->display);
	} else if (symbol == XKB_KEY_q) {
		if (server->focused) {
			wlr_xdg_toplevel_send_close(server->focused->toplevel);
		}
	} else if (symbol == XKB_KEY_j || symbol == XKB_KEY_k) {
		if (server->focused) {
			focus(server, neighbor(server->focused, symbol == XKB_KEY_j ? 1 : -1));
		}
	} else {
		return false;
	}
	return true;
}

static bool change_terminal(struct server *server, xkb_keysym_t symbol) {
	if (symbol < XKB_KEY_XF86Switch_VT_1 || symbol > XKB_KEY_XF86Switch_VT_12) {
		return false;
	}
	if (server->session) {
		wlr_session_change_vt(server->session, symbol - XKB_KEY_XF86Switch_VT_1 + 1);
	}
	return true;
}

static void keyboard_modifiers(struct wl_listener *listener, void *data) {
	struct keyboard *keyboard = wl_container_of(listener, keyboard, modifiers);
	wlr_seat_set_keyboard(keyboard->server->seat, keyboard->handle);
	wlr_seat_keyboard_notify_modifiers(keyboard->server->seat, &keyboard->handle->modifiers);
}

static void keyboard_key(struct wl_listener *listener, void *data) {
	struct keyboard *keyboard = wl_container_of(listener, keyboard, key);
	struct server *server = keyboard->server;
	struct wlr_keyboard_key_event *event = data;
	uint32_t held = wlr_keyboard_get_modifiers(keyboard->handle);
	bool handled = false;
	if (event->state == WL_KEYBOARD_KEY_STATE_PRESSED) {
		const xkb_keysym_t *symbols;
		int count = xkb_state_key_get_syms(keyboard->handle->xkb_state, event->keycode + 8, &symbols);
		for (int index = 0; index < count; index++) {
			handled |= change_terminal(server, symbols[index]);
			if (held & server->modifier) {
				handled |= shortcut(server, symbols[index], held & WLR_MODIFIER_SHIFT);
			}
		}
	}
	if (handled) {
		return;
	}
	wlr_seat_set_keyboard(server->seat, keyboard->handle);
	wlr_seat_keyboard_notify_key(server->seat, event->time_msec, event->keycode, event->state);
}

static void keyboard_destroy(struct wl_listener *listener, void *data) {
	struct keyboard *keyboard = wl_container_of(listener, keyboard, destroy);
	wl_list_remove(&keyboard->modifiers.link);
	wl_list_remove(&keyboard->key.link);
	wl_list_remove(&keyboard->destroy.link);
	free(keyboard);
}

static void add_keyboard(struct server *server, struct wlr_input_device *device) {
	struct keyboard *keyboard = calloc(1, sizeof(*keyboard));
	keyboard->server = server;
	keyboard->handle = wlr_keyboard_from_input_device(device);
	struct xkb_context *context = xkb_context_new(XKB_CONTEXT_NO_FLAGS);
	struct xkb_keymap *keymap = xkb_keymap_new_from_names(context, NULL, XKB_KEYMAP_COMPILE_NO_FLAGS);
	wlr_keyboard_set_keymap(keyboard->handle, keymap);
	xkb_keymap_unref(keymap);
	xkb_context_unref(context);
	wlr_keyboard_set_repeat_info(keyboard->handle, 25, 600);
	listen(&keyboard->modifiers, &keyboard->handle->events.modifiers, keyboard_modifiers);
	listen(&keyboard->key, &keyboard->handle->events.key, keyboard_key);
	listen(&keyboard->destroy, &device->events.destroy, keyboard_destroy);
	wlr_seat_set_keyboard(server->seat, keyboard->handle);
}

static void new_input(struct wl_listener *listener, void *data) {
	struct server *server = wl_container_of(listener, server, new_input);
	struct wlr_input_device *device = data;
	if (device->type == WLR_INPUT_DEVICE_KEYBOARD) {
		add_keyboard(server, device);
	} else if (device->type == WLR_INPUT_DEVICE_POINTER) {
		wlr_cursor_attach_input_device(server->cursor, device);
	}
	wlr_seat_set_capabilities(server->seat, WL_SEAT_CAPABILITY_POINTER | WL_SEAT_CAPABILITY_KEYBOARD);
}

static struct window *window_at(struct server *server, struct wlr_surface **surface, double *x, double *y) {
	struct wlr_scene_node *node = wlr_scene_node_at(&server->window_layer->node, server->cursor->x, server->cursor->y, x, y);
	if (!node || node->type != WLR_SCENE_NODE_BUFFER) {
		return NULL;
	}
	struct wlr_scene_surface *scene_surface = wlr_scene_surface_try_from_buffer(wlr_scene_buffer_from_node(node));
	if (!scene_surface) {
		return NULL;
	}
	*surface = scene_surface->surface;
	struct wlr_scene_tree *tree = node->parent;
	while (tree && !tree->node.data) {
		tree = tree->node.parent;
	}
	return tree ? tree->node.data : NULL;
}

static void point(struct server *server, uint32_t time) {
	struct wlr_surface *surface = NULL;
	double x, y;
	window_at(server, &surface, &x, &y);
	if (!surface) {
		wlr_cursor_set_xcursor(server->cursor, server->cursor_theme, "default");
		wlr_seat_pointer_clear_focus(server->seat);
		return;
	}
	wlr_seat_pointer_notify_enter(server->seat, surface, x, y);
	wlr_seat_pointer_notify_motion(server->seat, time, x, y);
}

static void cursor_motion(struct wl_listener *listener, void *data) {
	struct server *server = wl_container_of(listener, server, motion);
	struct wlr_pointer_motion_event *event = data;
	wlr_cursor_move(server->cursor, &event->pointer->base, event->delta_x, event->delta_y);
	point(server, event->time_msec);
}

static void cursor_motion_absolute(struct wl_listener *listener, void *data) {
	struct server *server = wl_container_of(listener, server, motion_absolute);
	struct wlr_pointer_motion_absolute_event *event = data;
	wlr_cursor_warp_absolute(server->cursor, &event->pointer->base, event->x, event->y);
	point(server, event->time_msec);
}

static void cursor_button(struct wl_listener *listener, void *data) {
	struct server *server = wl_container_of(listener, server, button);
	struct wlr_pointer_button_event *event = data;
	wlr_seat_pointer_notify_button(server->seat, event->time_msec, event->button, event->state);
	if (event->state != WL_POINTER_BUTTON_STATE_PRESSED) {
		return;
	}
	struct wlr_surface *surface = NULL;
	double x, y;
	struct window *window = window_at(server, &surface, &x, &y);
	if (window) {
		focus(server, window);
	}
}

static void cursor_axis(struct wl_listener *listener, void *data) {
	struct server *server = wl_container_of(listener, server, axis);
	struct wlr_pointer_axis_event *event = data;
	wlr_seat_pointer_notify_axis(server->seat, event->time_msec, event->orientation, event->delta,
		event->delta_discrete, event->source, event->relative_direction);
}

static void cursor_frame(struct wl_listener *listener, void *data) {
	struct server *server = wl_container_of(listener, server, frame);
	wlr_seat_pointer_notify_frame(server->seat);
}

static void seat_set_cursor(struct wl_listener *listener, void *data) {
	struct server *server = wl_container_of(listener, server, set_cursor);
	struct wlr_seat_pointer_request_set_cursor_event *event = data;
	if (event->seat_client == server->seat->pointer_state.focused_client) {
		wlr_cursor_set_surface(server->cursor, event->surface, event->hotspot_x, event->hotspot_y);
	}
}

static void seat_set_selection(struct wl_listener *listener, void *data) {
	struct server *server = wl_container_of(listener, server, set_selection);
	struct wlr_seat_request_set_selection_event *event = data;
	wlr_seat_set_selection(server->seat, event->source, event->serial);
}

static void seat_focus_change(struct wl_listener *listener, void *data) {
	struct server *server = wl_container_of(listener, server, focus_change);
	struct wlr_seat_pointer_focus_change_event *event = data;
	if (!event->new_surface) {
		wlr_cursor_set_xcursor(server->cursor, server->cursor_theme, "default");
	}
}

static void output_frame(struct wl_listener *listener, void *data) {
	struct output *output = wl_container_of(listener, output, frame);
	struct wlr_scene_output *view = wlr_scene_get_scene_output(output->server->scene, output->handle);
	wlr_scene_output_commit(view, NULL);
	struct timespec now;
	clock_gettime(CLOCK_MONOTONIC, &now);
	wlr_scene_output_send_frame_done(view, &now);
}

static void output_request_state(struct wl_listener *listener, void *data) {
	struct output *output = wl_container_of(listener, output, request_state);
	const struct wlr_output_event_request_state *event = data;
	wlr_output_commit_state(output->handle, event->state);
}

static void output_destroy(struct wl_listener *listener, void *data) {
	struct output *output = wl_container_of(listener, output, destroy);
	wl_list_remove(&output->frame.link);
	wl_list_remove(&output->request_state.link);
	wl_list_remove(&output->destroy.link);
	free(output);
}

static void new_output(struct wl_listener *listener, void *data) {
	struct server *server = wl_container_of(listener, server, new_output);
	struct wlr_output *handle = data;
	wlr_output_init_render(handle, server->allocator, server->renderer);
	struct wlr_output_state state;
	wlr_output_state_init(&state);
	wlr_output_state_set_enabled(&state, true);
	struct wlr_output_mode *mode = wlr_output_preferred_mode(handle);
	if (mode) {
		wlr_output_state_set_mode(&state, mode);
	}
	wlr_output_commit_state(handle, &state);
	wlr_output_state_finish(&state);
	struct output *output = calloc(1, sizeof(*output));
	output->server = server;
	output->handle = handle;
	listen(&output->frame, &handle->events.frame, output_frame);
	listen(&output->request_state, &handle->events.request_state, output_request_state);
	listen(&output->destroy, &handle->events.destroy, output_destroy);
	struct wlr_output_layout_output *slot = wlr_output_layout_add_auto(server->layout, handle);
	wlr_scene_output_layout_add_output(server->scene_layout, slot, wlr_scene_output_create(server->scene, handle));
}

static void layout_changed(struct wl_listener *listener, void *data) {
	struct server *server = wl_container_of(listener, server, layout_change);
	arrange(server);
}

static void window_map(struct wl_listener *listener, void *data) {
	struct window *window = wl_container_of(listener, window, map);
	wl_list_insert(window->server->windows.prev, &window->link);
	wlr_xdg_toplevel_set_tiled(window->toplevel, WLR_EDGE_TOP | WLR_EDGE_BOTTOM | WLR_EDGE_LEFT | WLR_EDGE_RIGHT);
	arrange(window->server);
	focus(window->server, window);
}

static void window_unmap(struct wl_listener *listener, void *data) {
	struct window *window = wl_container_of(listener, window, unmap);
	struct server *server = window->server;
	struct window *next = wl_list_length(&server->windows) > 1 ? neighbor(window, -1) : NULL;
	wl_list_remove(&window->link);
	if (server->focused == window) {
		server->focused = NULL;
		focus(server, next);
	}
	arrange(server);
}

static void apply_decoration(struct window *window) {
	if (window->decoration && window->toplevel->base->initialized) {
		wlr_xdg_toplevel_decoration_v1_set_mode(window->decoration, WLR_XDG_TOPLEVEL_DECORATION_V1_MODE_SERVER_SIDE);
	}
}

static void window_commit(struct wl_listener *listener, void *data) {
	struct window *window = wl_container_of(listener, window, commit);
	if (!window->toplevel->base->initial_commit) {
		return;
	}
	apply_decoration(window);
	wlr_xdg_toplevel_set_size(window->toplevel, 0, 0);
}

static void window_refuse(struct window *window) {
	if (window->toplevel->base->initialized) {
		wlr_xdg_surface_schedule_configure(window->toplevel->base);
	}
}

static void window_maximize(struct wl_listener *listener, void *data) {
	struct window *window = wl_container_of(listener, window, maximize);
	window_refuse(window);
}

static void window_fullscreen(struct wl_listener *listener, void *data) {
	struct window *window = wl_container_of(listener, window, fullscreen);
	window_refuse(window);
}

static void drop_decoration(struct window *window) {
	if (!window->decoration) {
		return;
	}
	wl_list_remove(&window->decoration_mode.link);
	wl_list_remove(&window->decoration_destroy.link);
	window->decoration = NULL;
}

static void decoration_mode(struct wl_listener *listener, void *data) {
	struct window *window = wl_container_of(listener, window, decoration_mode);
	apply_decoration(window);
}

static void decoration_destroy(struct wl_listener *listener, void *data) {
	struct window *window = wl_container_of(listener, window, decoration_destroy);
	drop_decoration(window);
}

static void new_decoration(struct wl_listener *listener, void *data) {
	struct wlr_xdg_toplevel_decoration_v1 *decoration = data;
	struct wlr_scene_tree *tree = decoration->toplevel->base->data;
	struct window *window = tree->node.data;
	window->decoration = decoration;
	listen(&window->decoration_mode, &decoration->events.request_mode, decoration_mode);
	listen(&window->decoration_destroy, &decoration->events.destroy, decoration_destroy);
	apply_decoration(window);
}

static void window_destroy(struct wl_listener *listener, void *data) {
	struct window *window = wl_container_of(listener, window, destroy);
	drop_decoration(window);
	wl_list_remove(&window->map.link);
	wl_list_remove(&window->unmap.link);
	wl_list_remove(&window->commit.link);
	wl_list_remove(&window->destroy.link);
	wl_list_remove(&window->maximize.link);
	wl_list_remove(&window->fullscreen.link);
	free(window);
}

static void new_toplevel(struct wl_listener *listener, void *data) {
	struct server *server = wl_container_of(listener, server, new_toplevel);
	struct window *window = calloc(1, sizeof(*window));
	window->server = server;
	window->toplevel = data;
	window->tree = wlr_scene_xdg_surface_create(server->window_layer, window->toplevel->base);
	window->tree->node.data = window;
	window->toplevel->base->data = window->tree;
	struct wlr_surface *surface = window->toplevel->base->surface;
	listen(&window->map, &surface->events.map, window_map);
	listen(&window->unmap, &surface->events.unmap, window_unmap);
	listen(&window->commit, &surface->events.commit, window_commit);
	listen(&window->destroy, &window->toplevel->events.destroy, window_destroy);
	listen(&window->maximize, &window->toplevel->events.request_maximize, window_maximize);
	listen(&window->fullscreen, &window->toplevel->events.request_fullscreen, window_fullscreen);
}

static void popup_commit(struct wl_listener *listener, void *data) {
	struct popup *popup = wl_container_of(listener, popup, commit);
	if (popup->handle->base->initial_commit) {
		wlr_xdg_surface_schedule_configure(popup->handle->base);
	}
}

static void popup_destroy(struct wl_listener *listener, void *data) {
	struct popup *popup = wl_container_of(listener, popup, destroy);
	wl_list_remove(&popup->commit.link);
	wl_list_remove(&popup->destroy.link);
	free(popup);
}

static void new_popup(struct wl_listener *listener, void *data) {
	struct wlr_xdg_popup *handle = data;
	struct wlr_xdg_surface *parent = wlr_xdg_surface_try_from_wlr_surface(handle->parent);
	if (!parent) {
		return;
	}
	struct popup *popup = calloc(1, sizeof(*popup));
	popup->handle = handle;
	handle->base->data = wlr_scene_xdg_surface_create(parent->data, handle->base);
	listen(&popup->commit, &handle->base->surface->events.commit, popup_commit);
	listen(&popup->destroy, &handle->events.destroy, popup_destroy);
}

static const char *default_terminal(void) {
	static char command[PATH_MAX + 64];
	char path[PATH_MAX] = {0};
	if (readlink("/proc/self/exe", path, sizeof(path) - 1) < 0) {
		return "dterm";
	}
	snprintf(command, sizeof(command), "'%s/dterm'", dirname(path));
	return command;
}

static bool read_arguments(struct server *server, int count, char **arguments) {
	for (int index = 1; index < count; index += 2) {
		if (strcmp(arguments[index], "--terminal") != 0 || index + 1 >= count) {
			fprintf(stderr, "usage: dcompositor [--terminal COMMAND]\n");
			return false;
		}
		server->terminal = arguments[index + 1];
	}
	return true;
}

int main(int count, char **arguments) {
	struct server server = {0};
	server.terminal = default_terminal();
	if (!read_arguments(&server, count, arguments)) {
		return 2;
	}
	bool nested = getenv("WAYLAND_DISPLAY") || getenv("DISPLAY");
	server.modifier = nested ? WLR_MODIFIER_ALT : WLR_MODIFIER_LOGO;
	signal(SIGCHLD, SIG_IGN);
	wlr_log_init(WLR_ERROR, NULL);

	server.display = wl_display_create();
	server.backend = wlr_backend_autocreate(wl_display_get_event_loop(server.display), &server.session);
	if (!server.backend) {
		return 1;
	}
	server.renderer = wlr_renderer_autocreate(server.backend);
	if (!server.renderer) {
		return 1;
	}
	wlr_renderer_init_wl_display(server.renderer, server.display);
	server.allocator = wlr_allocator_autocreate(server.backend, server.renderer);
	if (!server.allocator) {
		return 1;
	}
	wlr_compositor_create(server.display, 5, server.renderer);
	wlr_subcompositor_create(server.display);
	wlr_data_device_manager_create(server.display);

	wl_list_init(&server.windows);
	server.layout = wlr_output_layout_create(server.display);
	server.scene = wlr_scene_create();
	server.scene_layout = wlr_scene_attach_output_layout(server.scene, server.layout);
	float background[4];
	palette_background(background);
	server.backdrop = wlr_scene_rect_create(&server.scene->tree, 0, 0, background);
	server.window_layer = wlr_scene_tree_create(&server.scene->tree);
	server.cursor = wlr_cursor_create();
	wlr_cursor_attach_output_layout(server.cursor, server.layout);
	server.cursor_theme = wlr_xcursor_manager_create(NULL, 24);
	server.seat = wlr_seat_create(server.display, "seat0");
	struct wlr_xdg_shell *shell = wlr_xdg_shell_create(server.display, 3);
	struct wlr_xdg_decoration_manager_v1 *decorations = wlr_xdg_decoration_manager_v1_create(server.display);

	listen(&server.new_output, &server.backend->events.new_output, new_output);
	listen(&server.new_input, &server.backend->events.new_input, new_input);
	listen(&server.layout_change, &server.layout->events.change, layout_changed);
	listen(&server.new_toplevel, &shell->events.new_toplevel, new_toplevel);
	listen(&server.new_popup, &shell->events.new_popup, new_popup);
	listen(&server.new_decoration, &decorations->events.new_toplevel_decoration, new_decoration);
	listen(&server.motion, &server.cursor->events.motion, cursor_motion);
	listen(&server.motion_absolute, &server.cursor->events.motion_absolute, cursor_motion_absolute);
	listen(&server.button, &server.cursor->events.button, cursor_button);
	listen(&server.axis, &server.cursor->events.axis, cursor_axis);
	listen(&server.frame, &server.cursor->events.frame, cursor_frame);
	listen(&server.set_cursor, &server.seat->events.request_set_cursor, seat_set_cursor);
	listen(&server.set_selection, &server.seat->events.request_set_selection, seat_set_selection);
	listen(&server.focus_change, &server.seat->pointer_state.events.focus_change, seat_focus_change);

	struct wl_event_loop *loop = wl_display_get_event_loop(server.display);
	struct wl_event_source *interrupt = wl_event_loop_add_signal(loop, SIGINT, stop, server.display);
	struct wl_event_source *terminate = wl_event_loop_add_signal(loop, SIGTERM, stop, server.display);

	const char *socket = wl_display_add_socket_auto(server.display);
	if (!socket || !wlr_backend_start(server.backend)) {
		wlr_backend_destroy(server.backend);
		wl_display_destroy(server.display);
		return 1;
	}
	setenv("WAYLAND_DISPLAY", socket, true);
	unsetenv("DISPLAY");
	printf("dcompositor on %s, modifier %s\n", socket, nested ? "Alt" : "Super");
	fflush(stdout);
	wl_display_run(server.display);

	wl_display_destroy_clients(server.display);
	wl_event_source_remove(interrupt);
	wl_event_source_remove(terminate);
	struct wl_listener *listeners[] = {&server.new_output, &server.new_input, &server.layout_change, &server.new_toplevel,
		&server.new_popup, &server.new_decoration, &server.motion, &server.motion_absolute, &server.button, &server.axis,
		&server.frame, &server.set_cursor, &server.set_selection, &server.focus_change};
	for (size_t index = 0; index < sizeof(listeners) / sizeof(listeners[0]); index++) {
		wl_list_remove(&listeners[index]->link);
	}
	wlr_scene_node_destroy(&server.scene->tree.node);
	wlr_xcursor_manager_destroy(server.cursor_theme);
	wlr_cursor_destroy(server.cursor);
	wlr_allocator_destroy(server.allocator);
	wlr_renderer_destroy(server.renderer);
	wlr_backend_destroy(server.backend);
	wl_display_destroy(server.display);
	return 0;
}
