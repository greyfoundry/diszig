//! Interaction response lifecycle contracts.

const std = @import("std");
const diszig = @import("diszig");
const lifecycle = diszig.interactions.lifecycle;

test "deferred reply then edit preserves ephemeral visibility" {
    var tracker = lifecycle.Tracker.init(.application_command, 0);
    try tracker.acknowledge(.deferred_channel_message, .ephemeral, 100);
    try tracker.editOriginal(200, .ephemeral);
    try std.testing.expectError(error.EphemeralMismatch, tracker.editOriginal(200, .normal));

    try tracker.followup(300);
    try tracker.editFollowup(400);
    try tracker.deleteFollowup(500);
}

test "only one acknowledgement and the three second deadline" {
    var tracker = lifecycle.Tracker.init(.message_component, 10);
    try std.testing.expectError(
        error.DeadlineExceeded,
        tracker.acknowledge(.update_message, .normal, 3_011),
    );
    try tracker.acknowledge(.update_message, .normal, 3_010);
    try std.testing.expectError(
        error.AlreadyAcknowledged,
        tracker.acknowledge(.update_message, .normal, 3_020),
    );
}

test "modal is rejected for ping and modal submit" {
    var ping = lifecycle.Tracker.init(.ping, 0);
    try std.testing.expectError(error.DisallowedCallback, ping.acknowledge(.modal, .normal, 1));

    var submit = lifecycle.Tracker.init(.modal_submit, 0);
    try std.testing.expectError(error.DisallowedCallback, submit.acknowledge(.modal, .normal, 1));

    var component = lifecycle.Tracker.init(.message_component, 0);
    try component.acknowledge(.modal, .normal, 1);
    try std.testing.expectError(error.NotEditable, component.editOriginal(2, null));
}

test "token expiry and unacknowledged followups fail" {
    var tracker = lifecycle.Tracker.init(.application_command, 0);
    try tracker.acknowledge(.channel_message, .normal, 50);
    try std.testing.expect(tracker.canRespond(lifecycle.token_lifetime_ms));
    try std.testing.expect(!tracker.canRespond(lifecycle.token_lifetime_ms + 1));
    try std.testing.expectError(error.TokenExpired, tracker.followup(lifecycle.token_lifetime_ms + 1));

    var unacked = lifecycle.Tracker.init(.application_command, 0);
    try std.testing.expectError(error.NoInitialResponse, unacked.deleteOriginal(10));
}

test "response data forms and callback kinds" {
    try (lifecycle.Response{ .callback = .modal, .data = .modal }).validate(.message_component);
    try (lifecycle.Response{ .callback = .autocomplete_result, .data = .autocomplete }).validate(.autocomplete);
    try std.testing.expectError(
        error.InvalidDataForm,
        (lifecycle.Response{ .callback = .deferred_channel_message, .data = .modal }).validate(.application_command),
    );
    try std.testing.expectError(
        error.DisallowedCallback,
        (lifecycle.Response{ .callback = .update_message, .data = .message }).validate(.application_command),
    );
}
