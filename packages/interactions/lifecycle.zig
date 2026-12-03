//! Interaction response lifecycle: callback types, data forms, deadlines and
//! followups.
//!
//! The tracker is transport-agnostic and uses caller-supplied monotonic
//! milliseconds. It allows exactly one initial acknowledgement, then permits
//! editing/deleting the original response and sending followups until the token
//! expires. It never sends a response on its own and never changes visibility.

const std = @import("std");

pub const Error = error{
    AlreadyAcknowledged,
    DeadlineExceeded,
    TokenExpired,
    DisallowedCallback,
    InvalidDataForm,
    EphemeralMismatch,
    NoInitialResponse,
    EphemeralNotAllowed,
    InvalidVisibility,
    NotEditable,
};

pub const InteractionType = enum(u8) {
    ping = 1,
    application_command = 2,
    message_component = 3,
    autocomplete = 4,
    modal_submit = 5,
};

pub const CallbackType = enum(u8) {
    pong = 1,
    channel_message = 4,
    deferred_channel_message = 5,
    deferred_update_message = 6,
    update_message = 7,
    autocomplete_result = 8,
    modal = 9,
    premium_required = 10,
    launch_activity = 12,
};

pub const Visibility = enum { normal, ephemeral };

pub const DataKind = enum { none, message, autocomplete, modal };

/// Documented token/initial-response budget.
pub const initial_deadline_ms: u64 = 3_000;
pub const token_lifetime_ms: u64 = 15 * 60 * 1_000;

pub const Response = struct {
    callback: CallbackType,
    visibility: Visibility = .normal,
    data: DataKind = .none,

    pub fn validate(self: Response, interaction_type: InteractionType) Error!void {
        if (!isCallbackAllowed(interaction_type, self.callback)) {
            return error.DisallowedCallback;
        }
        if (self.callback == .autocomplete_result and self.data != .autocomplete) {
            return error.InvalidDataForm;
        }
        if (self.callback == .modal and self.data != .modal) return error.InvalidDataForm;
        if (self.callback == .pong and self.data != .none) return error.InvalidDataForm;
        if (self.callback == .premium_required or self.callback == .launch_activity) {
            if (self.data != .none) return error.InvalidDataForm;
        }
        if (isMessageCallback(self.callback) and self.data != .message and self.data != .none) {
            return error.InvalidDataForm;
        }
        if ((self.callback == .channel_message or self.callback == .update_message) and self.data != .message) {
            return error.InvalidDataForm;
        }
        if (isUpdateCallback(self.callback) and self.visibility == .ephemeral) {
            return error.EphemeralNotAllowed;
        }
        if (self.callback == .autocomplete_result and self.visibility == .ephemeral) {
            return error.EphemeralNotAllowed;
        }
    }
};

pub fn isCallbackAllowed(interaction_type: InteractionType, callback: CallbackType) bool {
    return switch (interaction_type) {
        .ping => callback == .pong,
        .autocomplete => callback == .autocomplete_result,
        .application_command => switch (callback) {
            .channel_message, .deferred_channel_message, .modal, .premium_required, .launch_activity => true,
            else => false,
        },
        .message_component => switch (callback) {
            .channel_message,
            .deferred_channel_message,
            .deferred_update_message,
            .update_message,
            .modal,
            .premium_required,
            .launch_activity,
            => true,
            else => false,
        },
        .modal_submit => switch (callback) {
            .channel_message,
            .deferred_channel_message,
            .deferred_update_message,
            .update_message,
            .premium_required,
            => true,
            else => false,
        },
    };
}

fn isMessageCallback(callback: CallbackType) bool {
    return switch (callback) {
        .channel_message, .deferred_channel_message, .deferred_update_message, .update_message => true,
        else => false,
    };
}

fn isUpdateCallback(callback: CallbackType) bool {
    return callback == .deferred_update_message or callback == .update_message;
}

/// One interaction's acknowledgement/edit/followup state.
pub const Tracker = struct {
    interaction_type: InteractionType,
    created_ms: u64,
    acknowledged_ms: ?u64 = null,
    callback: ?CallbackType = null,
    visibility: ?Visibility = null,

    pub fn init(interaction_type: InteractionType, now_ms: u64) Tracker {
        return .{ .interaction_type = interaction_type, .created_ms = now_ms };
    }

    /// First acknowledgement. A second call is an explicit error rather than a
    /// silent overwrite. The deadline check uses the same injected clock.
    pub fn acknowledge(self: *Tracker, callback: CallbackType, visibility: Visibility, now_ms: u64) Error!void {
        if (self.acknowledged_ms != null) return error.AlreadyAcknowledged;
        if (now_ms < self.created_ms or now_ms - self.created_ms > initial_deadline_ms) {
            return error.DeadlineExceeded;
        }
        if (!isCallbackAllowed(self.interaction_type, callback)) return error.DisallowedCallback;
        if (isUpdateCallback(callback) and visibility != .normal) return error.EphemeralNotAllowed;
        if (callback == .autocomplete_result and visibility != .normal) return error.EphemeralNotAllowed;

        self.acknowledged_ms = now_ms;
        self.callback = callback;
        self.visibility = visibility;
    }

    pub fn isAcknowledged(self: Tracker) bool {
        return self.acknowledged_ms != null;
    }

    pub fn isExpired(self: Tracker, now_ms: u64) bool {
        return now_ms < self.created_ms or now_ms - self.created_ms > token_lifetime_ms;
    }

    pub fn canRespond(self: Tracker, now_ms: u64) bool {
        return self.isAcknowledged() and !self.isExpired(now_ms);
    }

    /// Editing the original response keeps the visibility chosen at
    /// acknowledgement. Deferred responses may be edited into a real message.
    pub fn editOriginal(self: Tracker, now_ms: u64, visibility: ?Visibility) Error!void {
        if (!self.isAcknowledged()) return error.NoInitialResponse;
        if (self.isExpired(now_ms)) return error.TokenExpired;
        if (!isMessageCallback(self.callback.?)) return error.NotEditable;
        if (visibility) |requested| {
            if (isUpdateCallback(self.callback.?) and requested == .ephemeral) {
                return error.EphemeralNotAllowed;
            }
            const current = self.visibility orelse .normal;
            if (requested != current) return error.EphemeralMismatch;
        }
    }

    pub fn deleteOriginal(self: Tracker, now_ms: u64) Error!void {
        if (!self.isAcknowledged()) return error.NoInitialResponse;
        if (self.isExpired(now_ms)) return error.TokenExpired;
        if (!isMessageCallback(self.callback.?)) return error.NotEditable;
    }

    /// Followups and followup edits share the token lifetime. Ephemerality is
    /// chosen per followup and never inferred.
    pub fn followup(self: Tracker, now_ms: u64) Error!void {
        if (!self.isAcknowledged()) return error.NoInitialResponse;
        if (self.isExpired(now_ms)) return error.TokenExpired;
        if (!isMessageCallback(self.callback.?)) return error.NotEditable;
    }

    pub fn editFollowup(self: Tracker, now_ms: u64) Error!void {
        try self.followup(now_ms);
    }

    pub fn deleteFollowup(self: Tracker, now_ms: u64) Error!void {
        try self.followup(now_ms);
    }
};

test "only one initial acknowledgement wins" {
    var tracker = Tracker.init(.application_command, 0);
    try tracker.acknowledge(.channel_message, .normal, 100);
    try std.testing.expectError(
        error.AlreadyAcknowledged,
        tracker.acknowledge(.channel_message, .normal, 150),
    );
    try std.testing.expectEqual(CallbackType.channel_message, tracker.callback.?);
}

test "missed initial deadline is an explicit failure" {
    var tracker = Tracker.init(.message_component, 1_000);
    try std.testing.expectError(
        error.DeadlineExceeded,
        tracker.acknowledge(.update_message, .normal, 4_001),
    );
    try std.testing.expect(!tracker.isAcknowledged());

    var on_time = Tracker.init(.message_component, 1_000);
    try on_time.acknowledge(.update_message, .normal, 4_000);
}

test "deferred ephemeral visibility is preserved" {
    var tracker = Tracker.init(.application_command, 0);
    try tracker.acknowledge(.deferred_channel_message, .ephemeral, 10);
    try tracker.editOriginal(20, null);
    try tracker.editOriginal(20, .ephemeral);
    try std.testing.expectError(error.EphemeralMismatch, tracker.editOriginal(20, .normal));
    try tracker.followup(20);
}

test "update callbacks reject ephemeral and inherit visibility" {
    var tracker = Tracker.init(.message_component, 0);
    try std.testing.expectError(
        error.EphemeralNotAllowed,
        tracker.acknowledge(.update_message, .ephemeral, 10),
    );
    try tracker.acknowledge(.update_message, .normal, 10);
    try std.testing.expectError(error.EphemeralNotAllowed, tracker.editOriginal(20, .ephemeral));
}

test "modal replies are limited to documented interaction kinds" {
    var ping = Tracker.init(.ping, 0);
    try std.testing.expectError(
        error.DisallowedCallback,
        ping.acknowledge(.modal, .normal, 1),
    );

    var modal_submit = Tracker.init(.modal_submit, 0);
    try std.testing.expectError(
        error.DisallowedCallback,
        modal_submit.acknowledge(.modal, .normal, 1),
    );

    var component = Tracker.init(.message_component, 0);
    try component.acknowledge(.modal, .normal, 1);
}

test "autocomplete accepts only result callbacks" {
    var tracker = Tracker.init(.autocomplete, 0);
    try std.testing.expectError(
        error.DisallowedCallback,
        tracker.acknowledge(.channel_message, .normal, 10),
    );
    try tracker.acknowledge(.autocomplete_result, .normal, 10);
}

test "response data forms match the callback" {
    try (Response{ .callback = .channel_message, .data = .message }).validate(.application_command);
    try std.testing.expectError(
        error.InvalidDataForm,
        (Response{ .callback = .channel_message, .data = .none }).validate(.application_command),
    );
    try std.testing.expectError(
        error.InvalidDataForm,
        (Response{ .callback = .autocomplete_result, .data = .none }).validate(.autocomplete),
    );
    try (Response{ .callback = .autocomplete_result, .data = .autocomplete }).validate(.autocomplete);
    try std.testing.expectError(
        error.InvalidDataForm,
        (Response{ .callback = .modal, .data = .message }).validate(.message_component),
    );
}

test "edits and followups fail after the token expires" {
    var tracker = Tracker.init(.application_command, 0);
    try tracker.acknowledge(.channel_message, .normal, 100);
    try tracker.editOriginal(token_lifetime_ms, null);
    try std.testing.expectError(error.TokenExpired, tracker.editOriginal(token_lifetime_ms + 1, null));
    try std.testing.expectError(error.TokenExpired, tracker.followup(token_lifetime_ms + 1));

    var unacked = Tracker.init(.application_command, 0);
    try std.testing.expectError(error.NoInitialResponse, unacked.followup(10));
}
