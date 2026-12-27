const std = @import("std");
const diszig = @import("diszig");

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    if (args.len < 3) return error.MissingArguments;
    const mode = args[1];
    const port = try std.fmt.parseInt(u16, args[2], 10);

    var base_buffer: [64]u8 = undefined;
    const base = try std.fmt.bufPrint(&base_buffer, "http://127.0.0.1:{d}", .{port});

    // The global-429 modes deliberately bound admission so a server-advertised
    // minute cannot turn this probe into a one-minute sleep.
    const admission_wait_ms: u64 = if (std.mem.eql(u8, mode, "global-deadline")) 50 else 2000;

    var client = try diszig.rest.Client.init(init.gpa, init.io, .{
        .base_url = base,
        .auth = .{ .bearer = "abc" },
        .max_response_bytes = 4096,
        .max_admission_wait_ms = admission_wait_ms,
    });
    defer client.deinit();

    var stdout_buffer: [256]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &stdout_buffer);

    if (std.mem.eql(u8, mode, "get")) {
        var response = try client.send(.GET, "/ok", .{});
        defer response.deinit();
        try stdout.interface.print("status={d} body={s}\n", .{ response.status, response.body });
    } else if (std.mem.eql(u8, mode, "redirect")) {
        var response = try client.send(.GET, "/redirect", .{});
        defer response.deinit();
        try stdout.interface.print("status={d} body={s}\n", .{ response.status, response.body });
    } else if (std.mem.eql(u8, mode, "cross")) {
        _ = client.send(.GET, "/cross", .{}) catch |err| {
            try stdout.interface.print("error={s}\n", .{@errorName(err)});
            try stdout.interface.flush();
            return;
        };
        return error.ExpectedCrossOriginFailure;
    } else if (std.mem.eql(u8, mode, "retry")) {
        var response = try client.sendRetry(.GET, "/retry", .{}, .safe, .{
            .max_attempts = 2,
            .base_delay_ms = 10,
            .max_delay_ms = 20,
        });
        defer response.deinit();
        try stdout.interface.print("status={d} body={s}\n", .{ response.status, response.body });
    } else if (std.mem.eql(u8, mode, "rate")) {
        var response = try client.sendRetry(.GET, "/rate", .{}, .safe, .{
            .max_attempts = 1,
            .base_delay_ms = 1,
            .total_deadline_ms = 1000,
        });
        defer response.deinit();
        try stdout.interface.print("status={d} retry={?d}\n", .{ response.status, response.rate.retry_after_ms });
    } else if (std.mem.eql(u8, mode, "user")) {
        var facade = try diszig.client.Client.init(init.gpa, init.io, .{
            .rest = .{
                .base_url = base,
                .auth = .{ .bearer = "abc" },
                .max_response_bytes = 4096,
            },
        });
        defer facade.deinit();
        var user = (try facade.fetchUser(try diszig.Snowflake.parse("1"), .{})) orelse return error.MissingUser;
        defer user.deinit(init.gpa);
        try stdout.interface.print("user={s}\n", .{user.username.?});
    } else if (std.mem.eql(u8, mode, "fetch-message")) {
        var facade = try diszig.client.Client.init(init.gpa, init.io, .{
            .rest = .{
                .base_url = base,
                .auth = .{ .bearer = "abc" },
                .max_response_bytes = 4096,
            },
        });
        defer facade.deinit();
        const channel = try diszig.Snowflake.parse("2");
        const message = try diszig.Snowflake.parse("3");
        var first = (try facade.fetchMessage(channel, message, .{})) orelse return error.MissingMessage;
        defer first.deinit(init.gpa);
        var second = (try facade.fetchMessage(channel, message, .{})) orelse return error.MissingMessage;
        defer second.deinit(init.gpa);
        try stdout.interface.print("message={s}\n", .{first.content.get().?});
    } else if (std.mem.eql(u8, mode, "fetch-channel") or std.mem.eql(u8, mode, "fetch-obfuscated-channel")) {
        var facade = try diszig.client.Client.init(init.gpa, init.io, .{
            .rest = .{
                .base_url = base,
                .auth = .{ .bearer = "abc" },
                .max_response_bytes = 4096,
            },
        });
        defer facade.deinit();
        const channel = try diszig.Snowflake.parse("2");
        if (std.mem.eql(u8, mode, "fetch-obfuscated-channel")) {
            const parsed = try std.json.parseFromSlice(diszig.protocol.events.channels.Channel, init.gpa,
                \\{"id":"2","type":0,"guild_id":"1","flags":131072,"name":"___hidden___"}
            , .{ .ignore_unknown_fields = true });
            defer parsed.deinit();
            try facade.managers().applyGatewayEvent(.{ .channel_update = parsed.value }, 0);
            var path_buffer: [64]u8 = undefined;
            var channels = try diszig.rest.endpoints.guilds.getChannels(&facade.rest, &path_buffer, try diszig.Snowflake.parse("1"));
            defer channels.deinit();
            if (channels.status != 200 or !std.mem.eql(u8, channels.body, "[]")) return error.UnexpectedChannelList;
            if (facade.managers().channelStatus(channel, 0) != .partial) return error.HiddenChannelLost;
        }
        var value = (try facade.fetchChannel(channel, .{})) orelse return error.MissingChannel;
        defer value.deinit(init.gpa);
        if (value.isObfuscated()) return error.HiddenChannelNotRefreshed;
        var cached = (try facade.fetchChannel(channel, .{})) orelse return error.MissingChannel;
        defer cached.deinit(init.gpa);
        if (cached.isObfuscated()) return error.HiddenChannelNotRefreshed;
        try stdout.interface.print("channel={s}\n", .{value.name.?});
    } else if (std.mem.eql(u8, mode, "fetch-guild")) {
        var facade = try diszig.client.Client.init(init.gpa, init.io, .{
            .rest = .{
                .base_url = base,
                .auth = .{ .bearer = "abc" },
                .max_response_bytes = 8192,
            },
        });
        defer facade.deinit();
        const guild = try diszig.Snowflake.parse("1");
        var value = (try facade.fetchGuild(guild, .{})) orelse return error.MissingGuild;
        defer value.deinit(init.gpa);
        try stdout.interface.print("guild={s}\n", .{value.name.?});
    } else if (std.mem.eql(u8, mode, "guild-vanity")) {
        var facade = try diszig.client.Client.init(init.gpa, init.io, .{
            .rest = .{
                .base_url = base,
                .auth = .{ .bearer = "abc" },
                .max_response_bytes = 4096,
            },
        });
        defer facade.deinit();
        const guild = try diszig.Snowflake.parse("1");
        var vanity = (try facade.fetchGuildVanity(guild)) orelse return error.MissingVanity;
        defer vanity.deinit(init.gpa);
        if (!std.mem.eql(u8, vanity.code, "vanity")) return error.WrongVanityCode;
        if (vanity.uses != 42) return error.WrongVanityUses;
        if (try facade.fetchGuildVanity(try diszig.Snowflake.parse("2")) != null) return error.UnexpectedVanity;
        try stdout.interface.print("vanity={s} uses={d}\n", .{ vanity.code, vanity.uses });
    } else if (std.mem.eql(u8, mode, "send-message")) {
        var facade = try diszig.client.Client.init(init.gpa, init.io, .{
            .rest = .{
                .base_url = base,
                .auth = .{ .bearer = "abc" },
                .max_response_bytes = 4096,
            },
        });
        defer facade.deinit();
        const channel = try diszig.Snowflake.parse("2");
        var sent = try facade.sendMessage(channel, "{\"content\":\"hello\"}", .{});
        defer sent.deinit(init.gpa);
        var edited = try facade.editMessage(channel, sent.id, "{\"content\":\"edited\"}", .{});
        defer edited.deinit(init.gpa);
        try facade.deleteMessage(channel, edited.id);
        if (facade.managers().messageStatus(edited.id, 0) != diszig.client.cache.Lookup.deleted) return error.DeleteNotTombstoned;
        try stdout.interface.print("sent={s} edited={s}\n", .{ sent.content.get().?, edited.content.get().? });
    } else if (std.mem.eql(u8, mode, "message-write")) {
        // Authenticated create then edit. The fixture records the request paths
        // and the bearer header, and stores both JSON bodies for inspection.
        var facade = try diszig.client.Client.init(init.gpa, init.io, .{
            .rest = .{
                .base_url = base,
                .auth = .{ .bearer = "abc" },
                .max_response_bytes = 4096,
            },
        });
        defer facade.deinit();
        const channel = try diszig.Snowflake.parse("2");
        var sent = try facade.sendMessage(channel, "{\"content\":\"hello\"}", .{});
        defer sent.deinit(init.gpa);
        var edited = try facade.editMessage(channel, sent.id, "{\"content\":\"edited\"}", .{});
        defer edited.deinit(init.gpa);
        if (!std.mem.eql(u8, sent.content.get().?, "hello")) return error.WrongCreatedMessage;
        if (!std.mem.eql(u8, edited.content.get().?, "edited")) return error.WrongEditedMessage;
        try stdout.interface.print("sent={s} edited={s}\n", .{ sent.content.get().?, edited.content.get().? });
    } else if (std.mem.eql(u8, mode, "message-forbidden")) {
        // A 403 is terminal: it must surface as UnexpectedStatus and the
        // non-idempotent write must be attempted exactly once.
        var facade = try diszig.client.Client.init(init.gpa, init.io, .{
            .rest = .{
                .base_url = base,
                .auth = .{ .bearer = "abc" },
                .max_response_bytes = 4096,
            },
        });
        defer facade.deinit();
        const channel = try diszig.Snowflake.parse("7");
        _ = facade.sendMessage(channel, "{\"content\":\"no\"}", .{}) catch |err| {
            try stdout.interface.print("error={s}\n", .{@errorName(err)});
            try stdout.interface.flush();
            return;
        };
        return error.ExpectedForbidden;
    } else if (std.mem.eql(u8, mode, "fetch-message-force")) {
        var facade = try diszig.client.Client.init(init.gpa, init.io, .{
            .rest = .{
                .base_url = base,
                .auth = .{ .bearer = "abc" },
                .max_response_bytes = 4096,
            },
        });
        defer facade.deinit();
        const channel = try diszig.Snowflake.parse("2");
        const message = try diszig.Snowflake.parse("3");
        var first = (try facade.fetchMessage(channel, message, .{ .force = true })) orelse return error.MissingMessage;
        defer first.deinit(init.gpa);
        var second = (try facade.fetchMessage(channel, message, .{ .force = true, .cache = false })) orelse return error.MissingMessage;
        defer second.deinit(init.gpa);
        try stdout.interface.print("force={s}\n", .{second.content.get().?});
    } else if (std.mem.eql(u8, mode, "current-user")) {
        var facade = try diszig.client.Client.init(init.gpa, init.io, .{
            .rest = .{
                .base_url = base,
                .auth = .{ .bearer = "abc" },
                .max_response_bytes = 4096,
            },
        });
        defer facade.deinit();
        var me = try facade.fetchCurrentUser(.{});
        defer me.deinit(init.gpa);
        var dm = try facade.createDm(me.id, .{});
        defer dm.deinit(init.gpa);
        try stdout.interface.print("me={s} dm={d}\n", .{ me.username.?, dm.id.toU64() });
    } else if (std.mem.eql(u8, mode, "reply")) {
        var facade = try diszig.client.Client.init(init.gpa, init.io, .{
            .rest = .{
                .base_url = base,
                .auth = .{ .bearer = "abc" },
                .max_response_bytes = 4096,
            },
        });
        defer facade.deinit();
        const builder = diszig.builders.Message{
            .content = .{ .value = "replying" },
            .reply = .{ .message_id = try diszig.Snowflake.parse("3") },
            .allowed_mentions = .{ .parse = .{ .users = true } },
        };
        try builder.validate();
        const body = try builder.toOwnedSlice(init.gpa);
        defer init.gpa.free(body);
        var message = try facade.sendMessage(
            try diszig.Snowflake.parse("2"),
            body,
            .{},
        );
        defer message.deinit(init.gpa);
        try stdout.interface.print("reply={s}\n", .{message.content.get().?});
    } else if (std.mem.eql(u8, mode, "upload")) {
        // Multipart reply with one small in-memory attachment. The fixture
        // verifies the framed body (payload_json + files[0]) and returns a
        // message-shaped response.
        var facade = try diszig.client.Client.init(init.gpa, init.io, .{
            .rest = .{
                .base_url = base,
                .auth = .{ .bearer = "abc" },
                .max_response_bytes = 4096,
            },
        });
        defer facade.deinit();
        const channel = try diszig.Snowflake.parse("2");
        const payload_json =
            "{\"content\":\"file reply\",\"message_reference\":{\"message_id\":\"3\"}}";
        const files = [_]diszig.client.Upload{.{
            .filename = "note.txt",
            .content_type = "text/plain",
            .bytes = "hello file",
        }};
        const boundary = "DISZIGBOUND";
        const body_len = try diszig.client.uploads.bodyLen(payload_json, &files, boundary, .{});
        const body_buffer = try arena.alloc(u8, body_len);
        var path_buffer: [128]u8 = undefined;
        var response = try diszig.client.uploads.send(
            &facade.rest,
            &path_buffer,
            body_buffer,
            channel,
            payload_json,
            &files,
            boundary,
            .{},
        );
        defer response.deinit();
        if (response.status != 200) return error.UnexpectedUploadStatus;
        if (std.mem.indexOf(u8, response.body, "\"id\":\"3\"") == null) return error.MissingUploadedMessage;
        try stdout.interface.print("upload=ok status={d} message=hello\n", .{response.status});
    } else if (std.mem.eql(u8, mode, "moderation")) {
        var facade = try diszig.client.Client.init(init.gpa, init.io, .{
            .rest = .{
                .base_url = base,
                .auth = .{ .bearer = "abc" },
                .max_response_bytes = 4096,
            },
        });
        defer facade.deinit();
        const guild = try diszig.Snowflake.parse("1");
        const user = try diszig.Snowflake.parse("1");
        const role = try diszig.Snowflake.parse("3");

        var member = (try facade.fetchMember(guild, user, .{})) orelse return error.MissingMember;
        defer member.deinit(init.gpa);

        try facade.addMemberRole(guild, user, role);
        const after_add = facade.managers().member(guild, user).?.roles orelse return error.RoleNotCached;
        if (after_add.len != 1 or after_add[0].toU64() != role.toU64()) return error.WrongCachedRole;

        try facade.removeMemberRole(guild, user, role);
        if (facade.managers().member(guild, user).?.roles != null) return error.RoleNotRemoved;

        try facade.kickMember(guild, user);
        if (facade.managers().memberStatus(guild, user, 0) != diszig.client.cache.Lookup.deleted) return error.KickNotTombstoned;

        try facade.banMember(guild, user, 0, "spam");
        try facade.unbanMember(guild, user, "appeal");

        var timed = try facade.timeoutMember(guild, user, "2026-01-01T00:05:00Z");
        defer timed.deinit(init.gpa);
        if (!std.mem.eql(u8, timed.nick.get().?, "timedout")) return error.TimeoutNotCached;
        try std.testing.expectError(
            error.InvalidTimestamp,
            facade.timeoutMember(guild, user, "not-a-time"),
        );
        try stdout.interface.print("moderation=ok\n", .{});
    } else if (std.mem.eql(u8, mode, "subscription")) {
        var facade = try diszig.client.Client.init(init.gpa, init.io, .{
            .rest = .{
                .base_url = base,
                .auth = .{ .bearer = "abc" },
                .max_response_bytes = 4096,
            },
        });
        defer facade.deinit();
        const sku = try diszig.Snowflake.parse("13");
        const subscription_id = try diszig.Snowflake.parse("14");
        var value = (try facade.fetchSubscription(sku, subscription_id)) orelse return error.MissingSubscription;
        defer value.deinit(init.gpa);
        if (value.sku_ids.?.len != 1) return error.WrongSkuCount;
        if (value.status == null) return error.MissingStatus;
        try stdout.interface.print("subscription={d}\n", .{value.id.toU64()});
    } else if (std.mem.eql(u8, mode, "entitlement")) {
        var facade = try diszig.client.Client.init(init.gpa, init.io, .{
            .rest = .{
                .base_url = base,
                .auth = .{ .bearer = "abc" },
                .max_response_bytes = 4096,
            },
        });
        defer facade.deinit();
        const app = try diszig.Snowflake.parse("10");
        const entitlement_id = try diszig.Snowflake.parse("12");
        var value = (try facade.fetchEntitlement(app, entitlement_id)) orelse return error.MissingEntitlement;
        defer value.deinit(init.gpa);
        if (value.sku_id == null or value.sku_id.?.toU64() != 13) return error.WrongSku;
        try facade.consumeEntitlement(app, entitlement_id);
        try stdout.interface.print("entitlement={d}\n", .{value.id.toU64()});
    } else if (std.mem.eql(u8, mode, "skus")) {
        var facade = try diszig.client.Client.init(init.gpa, init.io, .{
            .rest = .{
                .base_url = base,
                .auth = .{ .bearer = "abc" },
                .max_response_bytes = 4096,
            },
        });
        defer facade.deinit();
        const app = try diszig.Snowflake.parse("10");
        var list = try facade.listSkus(app);
        defer list.deinit(init.gpa);
        if (list.items.len != 1) return error.WrongSkuCount;
        const sku = list.items[0];
        if (sku.id.toU64() != 13) return error.WrongSkuId;
        if (sku.application_id.toU64() != 10) return error.WrongSkuApplication;
        if (sku.kind == null or sku.kind.? != 3) return error.WrongSkuType;
        if (!std.mem.eql(u8, sku.name, "Premium")) return error.WrongSkuName;
        if (!std.mem.eql(u8, sku.slug, "premium")) return error.WrongSkuSlug;
        if (sku.flags != 0) return error.WrongSkuFlags;
        try std.testing.expectError(error.UnexpectedStatus, facade.listSkus(try diszig.Snowflake.parse("11")));
        try stdout.interface.print("skus={d} sku={s}\n", .{ list.items.len, sku.name });
    } else if (std.mem.eql(u8, mode, "application-emoji")) {
        var facade = try diszig.client.Client.init(init.gpa, init.io, .{
            .rest = .{
                .base_url = base,
                .auth = .{ .bearer = "abc" },
                .max_response_bytes = 4096,
            },
        });
        defer facade.deinit();
        const app = try diszig.Snowflake.parse("10");
        const emoji_id = try diszig.Snowflake.parse("8");
        var list = try facade.listApplicationEmojis(app);
        defer list.deinit(init.gpa);
        if (list.items.len != 1) return error.WrongApplicationEmojiCount;
        var one = (try facade.fetchApplicationEmoji(app, emoji_id)) orelse return error.MissingApplicationEmoji;
        defer one.deinit(init.gpa);
        if (!std.mem.eql(u8, one.name.?, "wave")) return error.WrongApplicationEmoji;
        try stdout.interface.print("application-emojis={d} application-emoji={s}\n", .{
            list.items.len,
            one.name.?,
        });
    } else if (std.mem.eql(u8, mode, "application")) {
        var facade = try diszig.client.Client.init(init.gpa, init.io, .{
            .rest = .{
                .base_url = base,
                .auth = .{ .bearer = "abc" },
                .max_response_bytes = 8192,
            },
        });
        defer facade.deinit();
        var app = try facade.fetchCurrentApplication();
        defer app.deinit(init.gpa);
        if (!std.mem.eql(u8, app.name.?, "app")) return error.WrongApplication;
        if (app.bot_id == null or app.bot_id.?.toU64() != 11) return error.WrongBotId;

        const application_id = try diszig.Snowflake.parse("10");
        var fetched = (try facade.fetchApplication(application_id)) orelse return error.MissingApplication;
        defer fetched.deinit(init.gpa);
        const team = fetched.team orelse return error.MissingTeam;
        if (!std.mem.eql(u8, team.name, "team")) return error.WrongTeamName;
        if (team.members.len != 1) return error.WrongTeamMemberCount;
        if (!std.mem.eql(u8, team.members[0].role, "admin")) return error.WrongTeamRole;
        if (try facade.fetchApplication(try diszig.Snowflake.parse("11")) != null) return error.UnexpectedApplication;
        try stdout.interface.print("application={s} team={s}\n", .{ app.name.?, team.name });
    } else if (std.mem.eql(u8, mode, "automod")) {
        var facade = try diszig.client.Client.init(init.gpa, init.io, .{
            .rest = .{
                .base_url = base,
                .auth = .{ .bearer = "abc" },
                .max_response_bytes = 8192,
            },
        });
        defer facade.deinit();
        const guild = try diszig.Snowflake.parse("1");
        const rule_id = try diszig.Snowflake.parse("20");

        var list = try facade.listAutomodRules(guild);
        defer list.deinit(init.gpa);
        if (list.items.len != 1) return error.WrongAutomodRuleCount;
        const listed = list.items[0];
        if (listed.id.toU64() != 20) return error.WrongAutomodRuleId;
        if (listed.creator_id.toU64() != 2) return error.WrongAutomodCreator;
        if (!listed.enabled) return error.WrongAutomodEnabled;
        if (listed.event_kind == null or listed.event_kind.? != 1) return error.WrongAutomodEvent;
        if (listed.trigger_kind == null or listed.trigger_kind.? != 1) return error.WrongAutomodTrigger;
        const metadata = listed.trigger_metadata_json orelse return error.MissingAutomodMetadata;
        if (std.mem.indexOf(u8, metadata, "keyword_filter") == null) return error.WrongAutomodMetadata;
        if (std.mem.indexOf(u8, listed.actions_json, "\"type\":1") == null) return error.WrongAutomodActions;

        var one = (try facade.fetchAutomodRule(guild, rule_id)) orelse return error.MissingAutomodRule;
        defer one.deinit(init.gpa);
        if (!std.mem.eql(u8, one.name, "spam")) return error.WrongAutomodName;
        if (try facade.fetchAutomodRule(guild, try diszig.Snowflake.parse("21")) != null) {
            return error.UnexpectedAutomodRule;
        }

        var created = try facade.createAutomodRule(guild, "{\"name\":\"spam\"}", "create");
        defer created.deinit(init.gpa);
        var edited = try facade.editAutomodRule(guild, rule_id, "{\"enabled\":false}", null);
        defer edited.deinit(init.gpa);
        try facade.deleteAutomodRule(guild, rule_id, "done");
        try stdout.interface.print("automod={d} rule={s}\n", .{ list.items.len, one.name });
    } else if (std.mem.eql(u8, mode, "template")) {
        var facade = try diszig.client.Client.init(init.gpa, init.io, .{
            .rest = .{
                .base_url = base,
                .auth = .{ .bearer = "abc" },
                .max_response_bytes = 8192,
            },
        });
        defer facade.deinit();
        const guild = try diszig.Snowflake.parse("1");
        var public_template = (try facade.getPublicTemplate("abc")) orelse return error.MissingTemplate;
        defer public_template.deinit(init.gpa);
        if (!std.mem.eql(u8, public_template.name.?, "tpl")) return error.WrongTemplateName;
        var created = try facade.createGuildTemplate(guild, "{\"name\":\"tpl\"}");
        defer created.deinit(init.gpa);
        try facade.deleteGuildTemplate(guild, "abc");
        try stdout.interface.print("template={s}\n", .{public_template.code.?});
    } else if (std.mem.eql(u8, mode, "template-create-guild")) {
        var facade = try diszig.client.Client.init(init.gpa, init.io, .{
            .rest = .{
                .base_url = base,
                .auth = .{ .bearer = "abc" },
                .max_response_bytes = 8192,
            },
        });
        defer facade.deinit();
        var created = try facade.createGuildFromTemplate("abc", "{\"name\":\"createdguild\"}");
        defer created.deinit(init.gpa);
        if (!std.mem.eql(u8, created.name.?, "createdguild")) return error.WrongCreatedGuild;
        if (facade.managers().guild(created.id) == null) return error.CreatedGuildNotCached;
        try stdout.interface.print("created-guild={s}\n", .{created.name.?});
    } else if (std.mem.eql(u8, mode, "soundboard")) {
        var facade = try diszig.client.Client.init(init.gpa, init.io, .{
            .rest = .{
                .base_url = base,
                .auth = .{ .bearer = "abc" },
                .max_response_bytes = 4096,
            },
        });
        defer facade.deinit();
        const guild = try diszig.Snowflake.parse("1");
        const channel = try diszig.Snowflake.parse("2");
        const sound_id = try diszig.Snowflake.parse("8");

        var list = try facade.listGuildSounds(guild);
        defer list.deinit(init.gpa);
        if (list.items.len != 1) return error.WrongSoundCount;
        if (!std.mem.eql(u8, list.items[0].name.?, "bell")) return error.WrongSoundName;

        var one = (try facade.fetchGuildSound(guild, sound_id)) orelse return error.MissingSound;
        defer one.deinit(init.gpa);

        try facade.sendSound(channel, sound_id, guild);
        try stdout.interface.print("sounds={d}\n", .{list.items.len});
    } else if (std.mem.eql(u8, mode, "soundboard-manage")) {
        var facade = try diszig.client.Client.init(init.gpa, init.io, .{
            .rest = .{
                .base_url = base,
                .auth = .{ .bearer = "abc" },
                .max_response_bytes = 4096,
            },
        });
        defer facade.deinit();
        const guild = try diszig.Snowflake.parse("1");
        const sound_id = try diszig.Snowflake.parse("8");

        var created = try facade.createGuildSound(guild, "{\"name\":\"bell\"}", "create");
        defer created.deinit(init.gpa);
        var edited = try facade.editGuildSound(guild, sound_id, "{\"name\":\"bell2\"}", "edit");
        defer edited.deinit(init.gpa);
        if (!std.mem.eql(u8, edited.name.?, "bell2")) return error.SoundNotEdited;
        try facade.deleteGuildSound(guild, sound_id, "cleanup");
        try stdout.interface.print("soundboard-manage=ok\n", .{});
    } else if (std.mem.eql(u8, mode, "stickers")) {
        var facade = try diszig.client.Client.init(init.gpa, init.io, .{
            .rest = .{
                .base_url = base,
                .auth = .{ .bearer = "abc" },
                .max_response_bytes = 4096,
            },
        });
        defer facade.deinit();
        const guild = try diszig.Snowflake.parse("1");
        const sticker_id = try diszig.Snowflake.parse("8");

        var one = (try facade.fetchGuildSticker(guild, sticker_id)) orelse return error.MissingSticker;
        defer one.deinit(init.gpa);
        if (!std.mem.eql(u8, one.name.?, "party")) return error.WrongStickerName;
        if (try facade.fetchGuildSticker(guild, try diszig.Snowflake.parse("9"))) |_| {
            return error.UnexpectedSticker;
        }

        var list = try facade.listGuildStickers(guild);
        defer list.deinit(init.gpa);
        if (list.items.len != 1) return error.WrongStickerCount;
        if (!std.mem.eql(u8, list.items[0].tags.?, "party")) return error.WrongStickerTags;
        try stdout.interface.print("sticker={s} stickers={d}\n", .{ one.name.?, list.items.len });
    } else if (std.mem.eql(u8, mode, "sticker-manage")) {
        var facade = try diszig.client.Client.init(init.gpa, init.io, .{
            .rest = .{
                .base_url = base,
                .auth = .{ .bearer = "abc" },
                .max_response_bytes = 4096,
            },
        });
        defer facade.deinit();
        const guild = try diszig.Snowflake.parse("1");
        const sticker_id = try diszig.Snowflake.parse("8");

        var created = try facade.createGuildSticker(guild, "{\"name\":\"party\"}", "create");
        defer created.deinit(init.gpa);
        var edited = try facade.editGuildSticker(guild, sticker_id, "{\"name\":\"party2\"}", "edit");
        defer edited.deinit(init.gpa);
        if (!std.mem.eql(u8, edited.name.?, "party2")) return error.StickerNotEdited;
        try facade.deleteGuildSticker(guild, sticker_id, "cleanup");

        var packs = try facade.listStickerPacks();
        defer packs.deinit(init.gpa);
        if (packs.items.len != 1) return error.WrongPackCount;
        if (!std.mem.eql(u8, packs.items[0].name, "Pack")) return error.WrongPackName;
        if (packs.items[0].cover_sticker_id == null or packs.items[0].cover_sticker_id.?.toU64() != 20) {
            return error.WrongPackCover;
        }
        if (packs.items[0].stickers.len != 1) return error.WrongPackStickerCount;
        if (!std.mem.eql(u8, packs.items[0].stickers[0].name.?, "wave")) return error.WrongPackSticker;
        try stdout.interface.print("sticker-manage=ok packs=1 pack-stickers=1\n", .{});
    } else if (std.mem.eql(u8, mode, "invites")) {
        var facade = try diszig.client.Client.init(init.gpa, init.io, .{
            .rest = .{
                .base_url = base,
                .auth = .{ .bearer = "abc" },
                .max_response_bytes = 4096,
            },
        });
        defer facade.deinit();
        const channel = try diszig.Snowflake.parse("2");

        var invite = (try facade.fetchInvite("abc")) orelse return error.MissingInvite;
        defer invite.deinit(init.gpa);
        if (!std.mem.eql(u8, invite.code, "abc")) return error.WrongInviteCode;
        if (invite.guild_id == null or invite.guild_id.?.toU64() != 1) return error.WrongInviteGuild;
        if (invite.channel_id.toU64() != 2) return error.WrongInviteChannel;
        if (invite.inviter_id == null or invite.inviter_id.?.toU64() != 3) return error.WrongInviteInviter;
        if (invite.uses == null or invite.uses.? != 1) return error.WrongInviteUses;
        if (invite.max_uses == null or invite.max_uses.? != 5) return error.WrongInviteMaxUses;
        if (invite.max_age == null or invite.max_age.? != 3600) return error.WrongInviteMaxAge;
        if (invite.temporary == null or invite.temporary.?) return error.WrongInviteTemporary;
        if (invite.created_at == null or invite.expires_at == null) return error.MissingInviteTimes;
        if (try facade.fetchInvite("missing") != null) return error.UnexpectedInvite;

        var created = try facade.createChannelInvite(channel, "{\"max_age\":3600}");
        defer created.deinit(init.gpa);
        if (!std.mem.eql(u8, created.code, "abc")) return error.WrongCreatedInvite;
        try facade.deleteInvite("abc", "cleanup");
        try stdout.interface.print("invite={s} invite-missing=null\n", .{invite.code});
    } else if (std.mem.eql(u8, mode, "stages")) {
        var facade = try diszig.client.Client.init(init.gpa, init.io, .{
            .rest = .{
                .base_url = base,
                .auth = .{ .bearer = "abc" },
                .max_response_bytes = 4096,
            },
        });
        defer facade.deinit();
        const channel = try diszig.Snowflake.parse("2");

        var fetched = (try facade.fetchStageInstance(channel)) orelse return error.MissingStage;
        defer fetched.deinit(init.gpa);
        if (!std.mem.eql(u8, fetched.topic, "talk")) return error.WrongStageTopic;
        if (fetched.privacy_level == null or fetched.privacy_level.? != 2) return error.WrongPrivacyLevel;
        if (try facade.fetchStageInstance(try diszig.Snowflake.parse("3")) != null) {
            return error.UnexpectedStage;
        }

        var created = try facade.createStageInstance(channel, "{\"topic\":\"talk\"}");
        defer created.deinit(init.gpa);
        var edited = try facade.editStageInstance(channel, "{\"topic\":\"talk2\"}");
        defer edited.deinit(init.gpa);
        if (!std.mem.eql(u8, edited.topic, "talk2")) return error.StageNotEdited;
        try facade.deleteStageInstance(channel);
        try stdout.interface.print("stage=talk stage-edited=talk2\n", .{});
    } else if (std.mem.eql(u8, mode, "voice-regions")) {
        var facade = try diszig.client.Client.init(init.gpa, init.io, .{
            .rest = .{
                .base_url = base,
                .auth = .{ .bearer = "abc" },
                .max_response_bytes = 4096,
            },
        });
        defer facade.deinit();
        var regions = try facade.listVoiceRegions();
        defer regions.deinit(init.gpa);
        if (regions.items.len != 1) return error.WrongRegionCount;
        if (!std.mem.eql(u8, regions.items[0].id, "us-east")) return error.WrongRegionId;
        if (!regions.items[0].optimal) return error.RegionNotOptimal;
        if (regions.items[0].custom or regions.items[0].deprecated) return error.WrongRegionFlags;
        try stdout.interface.print("voice-regions=1 region=us-east\n", .{});
    } else if (std.mem.eql(u8, mode, "emoji")) {
        var facade = try diszig.client.Client.init(init.gpa, init.io, .{
            .rest = .{
                .base_url = base,
                .auth = .{ .bearer = "abc" },
                .max_response_bytes = 4096,
            },
        });
        defer facade.deinit();
        const guild = try diszig.Snowflake.parse("1");
        const emoji_id = try diszig.Snowflake.parse("8");
        var fetched = (try facade.fetchGuildEmoji(guild, emoji_id)) orelse return error.MissingEmoji;
        defer fetched.deinit(init.gpa);
        var created = try facade.createGuildEmoji(
            guild,
            "{\"name\":\"wave\",\"image\":\"data:image/png;base64,AA==\"}",
            "create",
        );
        defer created.deinit(init.gpa);
        try facade.deleteGuildEmoji(guild, emoji_id, "cleanup");
        try stdout.interface.print("emoji={s}\n", .{fetched.name.?});
    } else if (std.mem.eql(u8, mode, "ban-lookup")) {
        var facade = try diszig.client.Client.init(init.gpa, init.io, .{
            .rest = .{
                .base_url = base,
                .auth = .{ .bearer = "abc" },
                .max_response_bytes = 4096,
            },
        });
        defer facade.deinit();
        const guild = try diszig.Snowflake.parse("1");
        var ban = (try facade.fetchBan(guild, try diszig.Snowflake.parse("1"))) orelse return error.MissingBan;
        defer ban.deinit(init.gpa);
        if (!std.mem.eql(u8, ban.reason.?, "spam")) return error.WrongBanReason;
        if (try facade.fetchBan(guild, try diszig.Snowflake.parse("2")) != null) return error.UnexpectedBan;
        try stdout.interface.print("ban={s}\n", .{ban.username.?});
    } else if (std.mem.eql(u8, mode, "roles")) {
        var facade = try diszig.client.Client.init(init.gpa, init.io, .{
            .rest = .{
                .base_url = base,
                .auth = .{ .bearer = "abc" },
                .max_response_bytes = 4096,
            },
        });
        defer facade.deinit();
        const guild = try diszig.Snowflake.parse("1");
        const role = try diszig.Snowflake.parse("3");

        var fetched = (try facade.fetchRole(guild, role, .{})) orelse return error.MissingRole;
        defer fetched.deinit(init.gpa);
        var created = try facade.createRole(guild, "{\"name\":\"role\"}", "create");
        defer created.deinit(init.gpa);
        var edited = try facade.editRole(guild, role, "{\"name\":\"edited\"}", "edit");
        defer edited.deinit(init.gpa);
        if (!std.mem.eql(u8, edited.name.?, "edited")) return error.RoleNotEdited;

        try facade.deleteRole(guild, role, "delete");
        if (facade.managers().roleStatus(role, 0) != diszig.client.cache.Lookup.deleted) return error.RoleNotDeleted;
        try stdout.interface.print("roles=ok\n", .{});
    } else if (std.mem.eql(u8, mode, "guild-manage")) {
        var facade = try diszig.client.Client.init(init.gpa, init.io, .{
            .rest = .{
                .base_url = base,
                .auth = .{ .bearer = "abc" },
                .max_response_bytes = 4096,
            },
        });
        defer facade.deinit();
        const guild = try diszig.Snowflake.parse("1");
        const user = try diszig.Snowflake.parse("2");
        const channel = try diszig.Snowflake.parse("4");

        const payload =
            "{\"op\":0,\"t\":\"GUILD_CREATE\",\"s\":1,\"d\":{\"id\":\"1\",\"owner_id\":\"9\"," ++
            "\"roles\":[{\"id\":\"1\",\"name\":\"@everyone\",\"color\":0,\"colors\":{\"primary_color\":0},\"hoist\":false,\"position\":0,\"permissions\":\"1024\",\"managed\":false,\"mentionable\":false,\"flags\":0}]," ++
            "\"channels\":[{\"id\":\"4\",\"type\":0,\"guild_id\":\"1\",\"name\":\"general\"}]," ++
            "\"members\":[{\"user\":{\"id\":\"2\",\"username\":\"member\"},\"roles\":[],\"joined_at\":\"2026-01-01T00:00:00Z\"}]}}";
        _ = try facade.dispatch(init.gpa, .{
            .name = "GUILD_CREATE",
            .sequence = 1,
            .payload = payload,
        });
        if (facade.managers().memberStatus(guild, user, 0) != diszig.client.cache.Lookup.present) return error.MemberNotSeeded;

        var edited = try facade.editGuild(guild, "{\"name\":\"renamedguild\"}", "audit");
        defer edited.deinit(init.gpa);
        if (!std.mem.eql(u8, facade.managers().guild(guild).?.name.?, "renamedguild")) return error.GuildNotCached;

        try facade.leaveGuild(guild);
        if (facade.managers().guildStatus(guild, 0) != diszig.client.cache.Lookup.deleted) return error.GuildNotDeleted;
        if (facade.managers().memberStatus(guild, user, 0) != diszig.client.cache.Lookup.miss) return error.MemberNotDropped;
        if (facade.managers().channelStatus(channel, 0) != diszig.client.cache.Lookup.miss) return error.ChannelNotDropped;
        try stdout.interface.print("guild=managed\n", .{});
    } else if (std.mem.eql(u8, mode, "guild-delete")) {
        var facade = try diszig.client.Client.init(init.gpa, init.io, .{
            .rest = .{
                .base_url = base,
                .auth = .{ .bearer = "abc" },
                .max_response_bytes = 4096,
            },
        });
        defer facade.deinit();
        const guild = try diszig.Snowflake.parse("1");
        const user = try diszig.Snowflake.parse("2");
        const channel = try diszig.Snowflake.parse("4");

        const payload =
            "{\"op\":0,\"t\":\"GUILD_CREATE\",\"s\":1,\"d\":{\"id\":\"1\",\"owner_id\":\"9\"," ++
            "\"roles\":[{\"id\":\"1\",\"name\":\"@everyone\",\"color\":0,\"colors\":{\"primary_color\":0},\"hoist\":false,\"position\":0,\"permissions\":\"1024\",\"managed\":false,\"mentionable\":false,\"flags\":0}]," ++
            "\"channels\":[{\"id\":\"4\",\"type\":0,\"guild_id\":\"1\",\"name\":\"general\"}]," ++
            "\"members\":[{\"user\":{\"id\":\"2\",\"username\":\"member\"},\"roles\":[],\"joined_at\":\"2026-01-01T00:00:00Z\"}]}}";
        _ = try facade.dispatch(init.gpa, .{
            .name = "GUILD_CREATE",
            .sequence = 1,
            .payload = payload,
        });
        if (facade.managers().guildStatus(guild, 0) != diszig.client.cache.Lookup.present) return error.GuildNotSeeded;

        try facade.deleteGuild(guild);
        if (facade.managers().guildStatus(guild, 0) != diszig.client.cache.Lookup.deleted) return error.GuildNotDeleted;
        if (facade.managers().memberStatus(guild, user, 0) != diszig.client.cache.Lookup.miss) return error.MemberNotDropped;
        if (facade.managers().channelStatus(channel, 0) != diszig.client.cache.Lookup.miss) return error.ChannelNotDropped;
        try stdout.interface.print("guild-delete=ok\n", .{});
    } else if (std.mem.eql(u8, mode, "webhooks")) {
        var facade = try diszig.client.Client.init(init.gpa, init.io, .{
            .rest = .{
                .base_url = base,
                .auth = .{ .bearer = "abc" },
                .max_response_bytes = 4096,
            },
        });
        defer facade.deinit();
        const webhook_id = try diszig.Snowflake.parse("16");
        const token = "tok";

        var plain = (try facade.fetchWebhook(webhook_id)) orelse return error.MissingWebhook;
        defer plain.deinit(init.gpa);
        if (plain.has_token) return error.UnexpectedToken;

        var with_token = (try facade.fetchWebhookWithToken(webhook_id, token)) orelse return error.MissingWebhook;
        defer with_token.deinit(init.gpa);
        if (!with_token.has_token) return error.ExpectedTokenFlag;

        const created = try facade.executeWebhook(
            webhook_id,
            token,
            "{\"content\":\"hello\"}",
            true,
            null,
        );
        if (created) |raw| {
            var message = raw;
            defer message.deinit(init.gpa);
            if (!std.mem.eql(u8, message.content.get().?, "hello")) return error.WrongWebhookMessage;
        } else return error.MissingWebhookMessage;

        try facade.deleteWebhook(webhook_id, "cleanup");
        try facade.deleteWebhookWithToken(webhook_id, token);
        try stdout.interface.print("webhook={s}\n", .{plain.name.?});
    } else if (std.mem.eql(u8, mode, "webhook-responses")) {
        var facade = try diszig.client.Client.init(init.gpa, init.io, .{ .rest = .{
            .base_url = base,
            .auth = .{ .bearer = "abc" },
            .max_response_bytes = 4096,
        } });
        defer facade.deinit();
        const webhook_id = diszig.Snowflake.fromU64(16);
        if (try facade.executeWebhook(webhook_id, "empty", "{}", false, null)) |raw| {
            var message = raw;
            message.deinit(init.gpa);
            return error.ExpectedNoContent;
        }
        var forced = (try facade.executeWebhook(webhook_id, "forced", "{}", false, null)) orelse return error.MissingForcedResponse;
        defer forced.deinit(init.gpa);
        if (!std.mem.eql(u8, forced.content.get().?, "hello")) return error.WrongWebhookMessage;
        if (facade.executeWebhook(webhook_id, "malformed", "{}", false, null)) |raw| {
            if (raw) |value| {
                var message = value;
                message.deinit(init.gpa);
            }
            return error.ExpectedMalformedResponse;
        } else |err| {
            if (err != error.MissingField) return err;
        }
        var path_buffer: [256]u8 = undefined;
        var multipart = try diszig.rest.endpoints.interactions.execute(&facade.rest, &path_buffer, webhook_id, "multipart", "--diszig\r\nContent-Disposition: form-data; name=\"payload_json\"\r\n\r\n{}\r\n--diszig--\r\n", "multipart/form-data; boundary=diszig", .{ .wait = false });
        defer multipart.deinit();
        if (multipart.status != 200) return error.WrongMultipartResponse;
        var parsed = try std.json.parseFromSlice(std.json.Value, init.gpa, multipart.body, .{});
        defer parsed.deinit();
        if (!std.mem.eql(u8, parsed.value.object.get("content").?.string, "hello")) return error.WrongMultipartBody;
        if (facade.executeWebhook(webhook_id, "failure", "{}", false, null)) |raw| {
            if (raw) |value| {
                var message = value;
                message.deinit(init.gpa);
            }
            return error.ExpectedWebhookFailure;
        } else |err| {
            if (err != error.AmbiguousWrite) return err;
        }
        try stdout.interface.writeAll("webhook-responses=ok\n");
    } else if (std.mem.eql(u8, mode, "webhook-thread")) {
        var facade = try diszig.client.Client.init(init.gpa, init.io, .{
            .rest = .{
                .base_url = base,
                .auth = .{ .bearer = "abc" },
                .max_response_bytes = 4096,
            },
        });
        defer facade.deinit();
        const webhook_id = try diszig.Snowflake.parse("16");
        const thread_id = try diszig.Snowflake.parse("6");
        const created = try facade.executeWebhook(
            webhook_id,
            "tok",
            "{\"content\":\"hello\"}",
            true,
            thread_id,
        );
        if (created) |raw| {
            var message = raw;
            defer message.deinit(init.gpa);
            if (!std.mem.eql(u8, message.content.get().?, "hello")) return error.WrongWebhookMessage;
        } else return error.MissingWebhookMessage;
        try stdout.interface.print("webhook-thread=hello\n", .{});
    } else if (std.mem.eql(u8, mode, "webhook-message")) {
        var facade = try diszig.client.Client.init(init.gpa, init.io, .{
            .rest = .{
                .base_url = base,
                .auth = .{ .bearer = "abc" },
                .max_response_bytes = 4096,
            },
        });
        defer facade.deinit();
        const webhook_id = try diszig.Snowflake.parse("16");
        const message_id = try diszig.Snowflake.parse("3");
        const token = "tok";

        var fetched = (try facade.fetchWebhookMessage(webhook_id, token, message_id)) orelse return error.MissingWebhookMessage;
        defer fetched.deinit(init.gpa);
        if (!std.mem.eql(u8, fetched.content.get().?, "hello")) return error.WrongWebhookMessage;

        var edited = try facade.editWebhookMessage(
            webhook_id,
            token,
            message_id,
            "{\"content\":\"edited\"}",
        );
        defer edited.deinit(init.gpa);
        if (!std.mem.eql(u8, edited.content.get().?, "edited")) return error.WebhookMessageNotEdited;

        const missing = try diszig.Snowflake.parse("4");
        if (try facade.fetchWebhookMessage(webhook_id, token, missing) != null) return error.UnexpectedWebhookMessage;
        try stdout.interface.print("webhook-message={s}\n", .{edited.content.get().?});
    } else if (std.mem.eql(u8, mode, "webhook-manage")) {
        var facade = try diszig.client.Client.init(init.gpa, init.io, .{
            .rest = .{
                .base_url = base,
                .auth = .{ .bearer = "abc" },
                .max_response_bytes = 4096,
            },
        });
        defer facade.deinit();
        const channel = try diszig.Snowflake.parse("2");
        const webhook_id = try diszig.Snowflake.parse("16");

        var created = try facade.createWebhook(channel, "{\"name\":\"hook\"}");
        defer created.deinit(init.gpa);
        if (created.has_token) return error.UnexpectedToken;
        var edited = try facade.editWebhook(webhook_id, "{\"name\":\"hook2\"}", "edit");
        defer edited.deinit(init.gpa);
        if (!std.mem.eql(u8, edited.name.?, "hook2")) return error.WebhookNotEdited;
        try stdout.interface.print("webhook-manage={s}\n", .{edited.name.?});
    } else if (std.mem.eql(u8, mode, "scheduled")) {
        var facade = try diszig.client.Client.init(init.gpa, init.io, .{
            .rest = .{
                .base_url = base,
                .auth = .{ .bearer = "abc" },
                .max_response_bytes = 8192,
            },
        });
        defer facade.deinit();
        const guild = try diszig.Snowflake.parse("1");
        const event_id = try diszig.Snowflake.parse("15");

        var fetched = (try facade.fetchScheduledEvent(guild, event_id, true)) orelse return error.MissingEvent;
        defer fetched.deinit(init.gpa);
        if (fetched.user_count == null or fetched.user_count.? != 5) return error.WrongUserCount;
        if (!std.mem.eql(u8, fetched.location.?, "here")) return error.WrongLocation;

        var created = try facade.createScheduledEvent(guild, "{\"name\":\"event\"}", "create");
        defer created.deinit(init.gpa);
        var edited = try facade.editScheduledEvent(guild, event_id, "{\"name\":\"event\"}", "edit");
        defer edited.deinit(init.gpa);
        try facade.deleteScheduledEvent(guild, event_id, "cleanup");
        try stdout.interface.print("scheduled={s}\n", .{fetched.name.?});
    } else if (std.mem.eql(u8, mode, "forum")) {
        var facade = try diszig.client.Client.init(init.gpa, init.io, .{
            .rest = .{
                .base_url = base,
                .auth = .{ .bearer = "abc" },
                .max_response_bytes = 4096,
            },
        });
        defer facade.deinit();
        const channel = try diszig.Snowflake.parse("2");
        const tag_id = try diszig.Snowflake.parse("21");
        var updated = try facade.setForumTags(channel, &.{.{
            .id = tag_id,
            .name = @constCast("bug"),
            .moderated = true,
        }});
        defer updated.deinit(init.gpa);
        const tags = facade.managers().channel(channel).?.tags orelse return error.MissingTags;
        if (tags.len != 1 or tags[0].id.toU64() != tag_id.toU64()) return error.WrongTags;
        if (!std.mem.eql(u8, tags[0].name.?, "bug")) return error.WrongTagName;
        try stdout.interface.print("forum={s}\n", .{tags[0].name.?});
    } else if (std.mem.eql(u8, mode, "threads")) {
        var facade = try diszig.client.Client.init(init.gpa, init.io, .{
            .rest = .{
                .base_url = base,
                .auth = .{ .bearer = "abc" },
                .max_response_bytes = 4096,
            },
        });
        defer facade.deinit();
        const parent = try diszig.Snowflake.parse("5");
        const message = try diszig.Snowflake.parse("3");

        var started = try facade.startThread(parent, "{\"name\":\"thread\"}", .{});
        defer started.deinit(init.gpa);
        if (started.kind() != .public_thread) return error.WrongThreadKind;

        var anchored = try facade.createThreadFromMessage(
            try diszig.Snowflake.parse("2"),
            message,
            "{\"name\":\"anchor\"}",
            .{},
        );
        defer anchored.deinit(init.gpa);

        const thread_id = try diszig.Snowflake.parse("6");
        try facade.joinThread(thread_id);
        try facade.leaveThread(thread_id);

        var archived = try facade.setThreadArchived(thread_id, true, true);
        defer archived.deinit(init.gpa);
        try stdout.interface.print("thread={s} anchor={s}\n", .{ started.name.?, anchored.name.? });
    } else if (std.mem.eql(u8, mode, "edit-channel")) {
        var facade = try diszig.client.Client.init(init.gpa, init.io, .{
            .rest = .{
                .base_url = base,
                .auth = .{ .bearer = "abc" },
                .max_response_bytes = 4096,
            },
        });
        defer facade.deinit();
        const channel = try diszig.Snowflake.parse("2");
        var edited = try facade.editChannel(channel, "{\"name\":\"renamed\"}", .{});
        defer edited.deinit(init.gpa);
        if (edited.kind() != .guild_text) return error.WrongKind;
        if (facade.managers().channel(channel).?.name == null) return error.NotCached;
        try stdout.interface.print("channel={s} textlike={}\n", .{ edited.name.?, edited.isTextLike() });
    } else if (std.mem.eql(u8, mode, "move-channels")) {
        var facade = try diszig.client.Client.init(init.gpa, init.io, .{
            .rest = .{
                .base_url = base,
                .auth = .{ .bearer = "abc" },
                .max_response_bytes = 4096,
            },
        });
        defer facade.deinit();
        try facade.moveChannels(
            try diszig.Snowflake.parse("1"),
            "[{\"id\":\"2\",\"position\":1}]",
            "reorder",
        );
        try stdout.interface.print("moved=ok\n", .{});
    } else if (std.mem.eql(u8, mode, "reactions")) {
        var facade = try diszig.client.Client.init(init.gpa, init.io, .{
            .rest = .{
                .base_url = base,
                .auth = .{ .bearer = "abc" },
                .max_response_bytes = 4096,
            },
        });
        defer facade.deinit();
        const channel = try diszig.Snowflake.parse("2");
        const message = try diszig.Snowflake.parse("3");
        try facade.react(channel, message, "ok");
        try facade.removeReaction(channel, message, "ok");
        try stdout.interface.print("reactions=ok\n", .{});
    } else if (std.mem.eql(u8, mode, "pins")) {
        var facade = try diszig.client.Client.init(init.gpa, init.io, .{
            .rest = .{
                .base_url = base,
                .auth = .{ .bearer = "abc" },
                .max_response_bytes = 4096,
            },
        });
        defer facade.deinit();
        const channel = try diszig.Snowflake.parse("2");
        const message = try diszig.Snowflake.parse("3");
        try facade.pinMessage(channel, message);
        try facade.unpinMessage(channel, message);
        var crossposted = try facade.crosspostMessage(channel, message, .{});
        defer crossposted.deinit(init.gpa);
        try stdout.interface.print("pins=ok crosspost={s}\n", .{crossposted.content.get().?});
    } else if (std.mem.eql(u8, mode, "bulk-delete")) {
        var facade = try diszig.client.Client.init(init.gpa, init.io, .{
            .rest = .{
                .base_url = base,
                .auth = .{ .bearer = "abc" },
                .max_response_bytes = 4096,
            },
        });
        defer facade.deinit();
        const channel = try diszig.Snowflake.parse("2");
        const now_ms: u64 = @intCast(@divTrunc(std.Io.Timestamp.now(init.io, .real).nanoseconds, std.time.ns_per_ms));
        const first = try diszig.Snowflake.fromTimestampMs(now_ms - 1000);
        const second = try diszig.Snowflake.fromTimestampMs(now_ms - 2000);
        try facade.bulkDeleteMessages(channel, &.{ first, second });
        try std.testing.expectError(error.TooFewMessages, facade.bulkDeleteMessages(channel, &.{first}));
        try std.testing.expectError(error.DuplicateMessage, facade.bulkDeleteMessages(channel, &.{ first, first }));
        const old = try diszig.Snowflake.fromTimestampMs(now_ms - 15 * 24 * 60 * 60 * 1000);
        try std.testing.expectError(error.MessageTooOld, facade.bulkDeleteMessages(channel, &.{ first, old }));
        try stdout.interface.print("bulk=ok\n", .{});
    } else if (std.mem.eql(u8, mode, "fetch-member")) {
        var facade = try diszig.client.Client.init(init.gpa, init.io, .{
            .rest = .{
                .base_url = base,
                .auth = .{ .bearer = "abc" },
                .max_response_bytes = 4096,
            },
        });
        defer facade.deinit();
        const guild = try diszig.Snowflake.parse("1");
        const user = try diszig.Snowflake.parse("1");
        var value = (try facade.fetchMember(guild, user, .{})) orelse return error.MissingMember;
        defer value.deinit(init.gpa);
        try stdout.interface.print("member={s}\n", .{value.nick.get().?});
    } else if (std.mem.eql(u8, mode, "ban-list")) {
        var facade = try diszig.client.Client.init(init.gpa, init.io, .{
            .rest = .{
                .base_url = base,
                .auth = .{ .bearer = "abc" },
                .max_response_bytes = 4096,
            },
        });
        defer facade.deinit();
        const guild = try diszig.Snowflake.parse("1");
        var list = try facade.listBans(guild, .{ .limit = 10 });
        defer list.deinit(init.gpa);
        if (list.items.len != 1) return error.WrongBanCount;
        if (!std.mem.eql(u8, list.items[0].username.?, "tester")) return error.WrongBanUsername;
        if (!std.mem.eql(u8, list.items[0].reason.?, "spam")) return error.WrongBanReason;
        try stdout.interface.print("bans={d} ban-user={s}\n", .{ list.items.len, list.items[0].username.? });
    } else if (std.mem.eql(u8, mode, "audit-log")) {
        var facade = try diszig.client.Client.init(init.gpa, init.io, .{
            .rest = .{
                .base_url = base,
                .auth = .{ .bearer = "abc" },
                .max_response_bytes = 8192,
            },
        });
        defer facade.deinit();
        const guild = try diszig.Snowflake.parse("1");
        var log = try facade.fetchAuditLog(guild, .{ .limit = 10 });
        defer log.deinit();
        if (log.value.audit_log_entries.len != 1) return error.WrongAuditCount;
        if (log.value.users.len != 1) return error.WrongAuditUsers;
        try stdout.interface.print("audit={d} audit-user={d}\n", .{
            log.value.audit_log_entries.len,
            log.value.users[0].id.toU64(),
        });
    } else if (std.mem.eql(u8, mode, "thread-members")) {
        var facade = try diszig.client.Client.init(init.gpa, init.io, .{
            .rest = .{
                .base_url = base,
                .auth = .{ .bearer = "abc" },
                .max_response_bytes = 4096,
            },
        });
        defer facade.deinit();
        const thread = try diszig.Snowflake.parse("6");
        var list = try facade.listThreadMembers(thread, .{ .with_member = false, .limit = 10 });
        defer list.deinit(init.gpa);
        if (list.items.len != 1) return error.WrongThreadMemberCount;
        if (list.items[0].user_id.toU64() != 1) return error.WrongThreadMember;
        if (!std.mem.eql(u8, list.items[0].join_timestamp, "2026-01-01T00:00:00Z")) return error.WrongJoinTimestamp;
        try stdout.interface.print("thread-members={d} member-user={d}\n", .{
            list.items.len,
            list.items[0].user_id.toU64(),
        });
    } else if (std.mem.eql(u8, mode, "default-sounds")) {
        var facade = try diszig.client.Client.init(init.gpa, init.io, .{
            .rest = .{
                .base_url = base,
                .auth = .{ .bearer = "abc" },
                .max_response_bytes = 4096,
            },
        });
        defer facade.deinit();
        var list = try facade.listDefaultSounds();
        defer list.deinit(init.gpa);
        if (list.items.len != 1) return error.WrongDefaultSoundCount;
        if (!std.mem.eql(u8, list.items[0].name.?, "bell")) return error.WrongDefaultSound;
        try stdout.interface.print("default-sounds={d}\n", .{list.items.len});
    } else if (std.mem.eql(u8, mode, "current-guilds")) {
        var facade = try diszig.client.Client.init(init.gpa, init.io, .{
            .rest = .{
                .base_url = base,
                .auth = .{ .bearer = "abc" },
                .max_response_bytes = 4096,
            },
        });
        defer facade.deinit();
        var list = try facade.listCurrentUserGuilds(.{ .limit = 10 });
        defer list.deinit(init.gpa);
        if (list.items.len != 1) return error.WrongGuildCount;
        const item = list.items[0];
        if (!item.owner) return error.WrongOwnership;
        if (item.permissions != 2048) return error.WrongPermissions;
        const features = item.features orelse return error.MissingFeatures;
        if (features.len != 1 or !std.mem.eql(u8, features[0], "COMMUNITY")) return error.WrongFeatures;
        try stdout.interface.print("guilds={d} owner={} perms={d} feature={s}\n", .{
            list.items.len,
            item.owner,
            item.permissions,
            features[0],
        });
    } else if (std.mem.eql(u8, mode, "poll-end")) {
        var facade = try diszig.client.Client.init(init.gpa, init.io, .{
            .rest = .{
                .base_url = base,
                .auth = .{ .bearer = "abc" },
                .max_response_bytes = 4096,
            },
        });
        defer facade.deinit();
        var poll = try facade.endPoll(try diszig.Snowflake.parse("2"), try diszig.Snowflake.parse("3"));
        defer poll.deinit(init.gpa);
        if (!poll.is_finalized) return error.PollNotFinalized;
        if (poll.answers.len != 2) return error.WrongPollAnswers;
        var votes: i32 = 0;
        for (poll.answers) |answer| votes += answer.count;
        if (votes != 3) return error.WrongPollVotes;
        if (!poll.answers[0].me_voted) return error.MissingVoteFlag;
        try stdout.interface.print("poll={s} answers={d} votes={d}\n", .{
            poll.question.?,
            poll.answers.len,
            votes,
        });
    } else if (std.mem.eql(u8, mode, "empty")) {
        var response = try client.send(.GET, "/empty", .{});
        defer response.deinit();
        try stdout.interface.print("status={d} len={d}\n", .{ response.status, response.body.len });
    } else if (std.mem.eql(u8, mode, "global-deadline")) {
        // Route A reports a 60s global 429. The bounded retry policy must fail
        // closed with the 429 instead of sleeping, and route B must never be
        // sent while the global window is open.
        var first = try client.sendRetry(.GET, "/global-429", .{}, .safe, .{
            .max_attempts = 1,
            .base_delay_ms = 1,
            .total_deadline_ms = 1000,
        });
        defer first.deinit();
        try stdout.interface.print("first={d}\n", .{first.status});
        _ = client.send(.GET, "/ok", .{}) catch |err| {
            try stdout.interface.print("error={s}\n", .{@errorName(err)});
            try stdout.interface.flush();
            return;
        };
        return error.ExpectedDeadlineExceeded;
    } else if (std.mem.eql(u8, mode, "global-wait")) {
        // Route A reports a short global 429 with a fractional body wait and a
        // coarser header wait. Route B must wait for the body-derived window
        // and then succeed, not race ahead.
        var first = try client.send(.GET, "/global-short", .{});
        defer first.deinit();
        const started_ns = std.Io.Timestamp.now(init.io, .awake).nanoseconds;
        var second = try client.send(.GET, "/ok", .{});
        defer second.deinit();
        const elapsed_ns = std.Io.Timestamp.now(init.io, .awake).nanoseconds - started_ns;
        try stdout.interface.print("first={d} status={d} body={s} waited_ms={d}\n", .{
            first.status,
            second.status,
            second.body,
            @divTrunc(elapsed_ns, std.time.ns_per_ms),
        });
    } else {
        return error.UnknownMode;
    }
    try stdout.interface.flush();
}
