#!/usr/bin/env python3
"""Local REST transport checks: auth, redirects, 204, retry, rate waits and a global 429."""

import http.server
import json
import pathlib
import re
import subprocess
import sys
import threading

ROOT = pathlib.Path(__file__).resolve().parents[2]
EXE = ROOT / "zig-out" / "bin" / ("transport_probe.exe" if sys.platform == "win32" else "transport_probe")
ZIG = "zig"

records = {}

MESSAGE_JSON = (
    b'{"id":"3","channel_id":"2","type":0,"content":"hello","mentions":[],'
    b'"mention_roles":[],"attachments":[],"embeds":[],'
    b'"timestamp":"2026-01-01T00:00:00Z","edited_timestamp":null,"flags":0,'
    b'"components":[],"author":{"id":"1","username":"tester","discriminator":"0",'
    b'"public_flags":0,"flags":0,"global_name":null},"pinned":false,'
    b'"mention_everyone":false,"tts":false}'
)

EDITED_MESSAGE_JSON = MESSAGE_JSON.replace(
    b'"content":"hello"', b'"content":"edited"'
).replace(b'"edited_timestamp":null', b'"edited_timestamp":"2026-01-01T00:01:00Z"')

ROLE_JSON = (
    b'{"id":"3","name":"role","color":0,"colors":{"primary_color":0},"hoist":false,'
    b'"position":1,"permissions":"2048","managed":false,"mentionable":false,"flags":0}'
)
EDITED_ROLE_JSON = ROLE_JSON.replace(b'"name":"role"', b'"name":"edited"')

EMOJI_JSON = (
    b'{"id":"8","name":"wave","roles":[],"require_colons":true,"managed":false,'
    b'"animated":false,"available":true}'
)

SOUND_JSON = (
    b'{"name":"bell","sound_id":"8","volume":0.8,"emoji_id":null,"emoji_name":"bell",'
    b'"available":true,"guild_id":"1"}'
)
EDITED_SOUND_JSON = SOUND_JSON.replace(b'"name":"bell"', b'"name":"bell2"')

STICKER_JSON = (
    b'{"id":"8","name":"party","tags":"party","type":2,"format_type":1,'
    b'"description":null,"available":true,"guild_id":"1","user":null}'
)
EDITED_STICKER_JSON = STICKER_JSON.replace(b'"name":"party"', b'"name":"party2"')

PACK_STICKER_JSON = (
    b'{"id":"20","name":"wave","tags":"wave","type":1,"format_type":1,'
    b'"description":null,"pack_id":"19","sort_value":0}'
)

STICKER_PACKS_JSON = (
    b'{"sticker_packs":[{"id":"19","sku_id":"21","name":"Pack","description":"desc",'
    b'"cover_sticker_id":"20","banner_asset_id":null,"stickers":[' + PACK_STICKER_JSON + b"]}]}"
)

INVITE_JSON = (
    b'{"type":0,"code":"abc","guild_id":"1","channel":{"id":"2","type":0,'
    b'"name":"general"},"inviter":{"id":"3","username":"tester","discriminator":"0",'
    b'"public_flags":0,"flags":0,"global_name":null},"uses":1,"max_uses":5,'
    b'"max_age":3600,"temporary":false,"created_at":"2026-01-01T00:00:00Z",'
    b'"expires_at":"2026-01-08T00:00:00Z"}'
)

STAGE_JSON = (
    b'{"id":"22","guild_id":"1","channel_id":"2","topic":"talk","privacy_level":2,'
    b'"discoverable_disabled":true,"guild_scheduled_event_id":null}'
)
EDITED_STAGE_JSON = STAGE_JSON.replace(b'"topic":"talk"', b'"topic":"talk2"')

VOICE_REGIONS_JSON = (
    b'[{"id":"us-east","name":"US East","custom":false,"deprecated":false,'
    b'"optimal":true}]'
)

TEMPLATE_JSON = (
    b'{"code":"abc","name":"tpl","description":null,"usage_count":5,'
    b'"creator_id":"1","creator":{"id":"1","username":"tester","discriminator":"0",'
    b'"public_flags":0,"flags":0,"global_name":null},"created_at":"2026-01-01T00:00:00Z",'
    b'"updated_at":"2026-01-01T00:00:00Z","source_guild_id":"1",'
    b'"serialized_source_guild":{"name":"src","description":null,"region":null,'
    b'"verification_level":0,"default_message_notifications":0,'
    b'"explicit_content_filter":0,"preferred_locale":"en-US","afk_channel_id":null,'
    b'"afk_timeout":300,"system_channel_id":null,"system_channel_flags":0,'
    b'"roles":[],"channels":[]},"is_dirty":false}'
)

APP_JSON = (
    b'{"id":"10","name":"app","icon":null,"description":"desc","type":4,'
    b'"flags":0,"flags_new":0,"verify_key":"k","bot_public":true,'
    b'"bot_require_code_grant":false,"bot":{"id":"11","username":"bot",'
    b'"discriminator":"0","public_flags":0,"flags":0,"global_name":null}}'
)

APP_TEAM_JSON = (
    b'{"id":"10","name":"app","icon":null,"description":"desc","type":4,'
    b'"flags":0,"flags_new":0,"verify_key":"k","bot_public":true,'
    b'"bot_require_code_grant":false,"bot":{"id":"11","username":"bot",'
    b'"discriminator":"0","public_flags":0,"flags":0,"global_name":null},'
    b'"team":{"id":"40","icon":null,"name":"team","owner_user_id":"41",'
    b'"members":[{"user":{"id":"41","username":"owner","discriminator":"0",'
    b'"public_flags":0,"flags":0,"global_name":null},"team_id":"40",'
    b'"membership_state":2,"role":"admin","permissions":["administrator"]}]}}'
)

AUTOMOD_RULE_JSON = (
    b'{"id":"20","guild_id":"1","name":"spam","creator_id":"2","event_type":1,'
    b'"trigger_type":1,"trigger_metadata":{"keyword_filter":["badword"]},'
    b'"actions":[{"type":1,"metadata":{"custom_message":null}}],"enabled":true,'
    b'"exempt_roles":["3"],"exempt_channels":["4"]}'
)

AUTOMOD_RULES_JSON = b"[" + AUTOMOD_RULE_JSON + b"]"

ENTITLEMENT_JSON = (
    b'{"id":"12","sku_id":"13","application_id":"10","type":8,"deleted":false,'
    b'"starts_at":null,"ends_at":null,"user_id":"1","guild_id":null}'
)

SUBSCRIPTION_JSON = (
    b'{"id":"14","user_id":"1","sku_ids":["13"],"renewal_sku_ids":[],'
    b'"entitlement_ids":["12"],"current_period_start":"2026-01-01T00:00:00Z",'
    b'"current_period_end":"2026-02-01T00:00:00Z","status":0,"canceled_at":null,'
    b'"country":null}'
)

SCHEDULED_JSON = (
    b'{"id":"15","guild_id":"1","channel_id":null,"creator_id":"1","name":"event",'
    b'"description":null,"scheduled_start_time":"2026-01-01T00:00:00Z",'
    b'"scheduled_end_time":"2026-01-01T01:00:00Z","privacy_level":2,"status":1,'
    b'"entity_type":3,"entity_id":null,"entity_metadata":{"location":"here"},'
    b'"user_count":5,"image":null,"recurrence_rule":null}'
)

WEBHOOK_JSON = (
    b'{"id":"16","type":1,"guild_id":null,"channel_id":"2","name":"hook",'
    b'"avatar":null}'
)

WEBHOOK_TOKEN_JSON = (
    b'{"id":"16","type":1,"guild_id":null,"channel_id":"2","name":"hook",'
    b'"avatar":null,"token":"tok"}'
)

WEBHOOK_EDITED_JSON = WEBHOOK_JSON.replace(b'"name":"hook"', b'"name":"hook2"')

USER_JSON = (
    b'{"id":"1","username":"tester","discriminator":"0","public_flags":0,'
    b'"flags":0,"global_name":null}'
)

AUDIT_JSON = (
    b'{"audit_log_entries":[{"id":"20","action_type":10,"user_id":"1",'
    b'"target_id":"2","changes":[],"options":null,"reason":"why"}],'
    b'"users":[' + USER_JSON + b'],"integrations":[],"webhooks":[],'
    b'"guild_scheduled_events":[],"threads":[],"application_commands":[],'
    b'"auto_moderation_rules":[]}'
)

BANS_JSON = (
    b'[{"user":' + USER_JSON + b',"reason":"spam"}]'
)

THREAD_MEMBERS_JSON = (
    b'[{"id":"6","user_id":"1","join_timestamp":"2026-01-01T00:00:00Z","flags":0}]'
)

MY_GUILDS_JSON = (
    b'[{"id":"1","name":"testguild","icon":null,"banner":null,"owner":true,'
    b'"permissions":"2048","features":["COMMUNITY"],"approximate_member_count":5}]'
)

POLL_JSON = (
    b'{"question":{"text":"best?","emoji":null},'
    b'"answers":[{"answer_id":1,"poll_media":{"text":"a","emoji":null}},'
    b'{"answer_id":2,"poll_media":{"text":"b","emoji":{"id":null,"name":"x"}}}],'
    b'"expiry":"2026-01-01T00:00:00Z","allow_multiselect":false,"layout_type":1,'
    b'"results":{"is_finalized":true,"answer_counts":[{"id":1,"count":3,'
    b'"me_voted":true}]}}'
)

SKU_JSON = (
    b'{"id":"13","type":3,"application_id":"10","name":"Premium","slug":"premium","flags":0}'
)

SKUS_JSON = b"[" + SKU_JSON + b"]"

VANITY_JSON = b'{"code":"vanity","uses":42}'

CREATED_GUILD_JSON = (
    b'{"id":"30","name":"createdguild","icon":null,"description":null,"home_header":null,'
    b'"splash":null,"discovery_splash":null,"features":[],"banner":null,"owner_id":"1",'
    b'"application_id":null,"region":null,"afk_channel_id":null,"afk_timeout":300,'
    b'"system_channel_id":null,"system_channel_flags":0,"widget_enabled":false,'
    b'"widget_channel_id":null,"verification_level":0,"roles":[],'
    b'"default_message_notifications":0,"mfa_level":0,"explicit_content_filter":0,'
    b'"max_presences":null,"max_members":null,"max_stage_video_channel_users":null,'
    b'"max_video_channel_users":null,"vanity_url_code":null,"premium_tier":0,'
    b'"premium_subscription_count":0,"preferred_locale":"en-US","rules_channel_id":null,'
    b'"safety_alerts_channel_id":null,"public_updates_channel_id":null,'
    b'"premium_progress_bar_enabled":false,"nsfw":false,"nsfw_level":0,'
    b'"emojis":[],"stickers":[],"incidents_data":null}'
)



class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *_args):
        pass

    def _send(self, status, body=b"", location=None, headers=None):
        self.send_response(status)
        self.send_header("Content-Length", str(len(body)))
        if location:
            self.send_header("Location", location)
        if headers:
            for name, value in headers.items():
                self.send_header(name, value)
        self.end_headers()
        self.wfile.write(body)

    def _begin(self):
        port = self.server.server_address[1]
        records.setdefault(port, []).append((self.path, self.headers.get("Authorization")))

    def _read_body(self):
        length = int(self.headers.get("Content-Length") or 0)
        return self.rfile.read(length) if length else b""

    def do_POST(self):
        self._begin()
        body = self._read_body()
        if self.path == "/channels/2/messages":
            content_type = self.headers.get("Content-Type") or ""
            if content_type.startswith("multipart/form-data"):
                records["upload_body"] = body
                records["upload_content_type"] = content_type
            else:
                records["sent_body"] = json.loads(body)
            self._send(200, MESSAGE_JSON)
        elif self.path == "/channels/7/messages":
            self._send(403, b'{"message":"Missing Permissions","code":50013}')
        elif self.path == "/channels/2/messages/3/crosspost":
            self._send(200, MESSAGE_JSON)
        elif self.path == "/channels/2/messages/bulk-delete":
            ids = json.loads(body)["messages"]
            records["bulk_ids"] = ids
            self._send(204)
        elif self.path == "/users/@me/channels":
            self._send(200, b'{"id":"9","type":1,"recipients":[]}')
        elif self.path == "/channels/5/threads":
            self._send(200, b'{"id":"6","type":11,"guild_id":"1","name":"thread","parent_id":"5"}')
        elif self.path == "/channels/2/messages/3/threads":
            self._send(200, b'{"id":"7","type":11,"guild_id":"1","name":"anchor","parent_id":"2"}')
        elif self.path == "/guilds/1/roles":
            self._send(200, ROLE_JSON)
        elif self.path == "/guilds/1/emojis":
            self._send(200, EMOJI_JSON)
        elif self.path == "/guilds/1/soundboard-sounds":
            self._send(200, SOUND_JSON)
        elif self.path == "/channels/2/webhooks":
            self._send(200, WEBHOOK_JSON)
        elif self.path == "/channels/2/invites":
            self._send(200, INVITE_JSON)
        elif self.path == "/guilds/1/stickers":
            self._send(200, STICKER_JSON)
        elif self.path == "/stage-instances":
            self._send(200, STAGE_JSON)
        elif self.path == "/channels/2/send-soundboard-sound":
            self._send(204)
        elif self.path == "/guilds/1/templates":
            self._send(200, TEMPLATE_JSON)
        elif self.path == "/guilds/1/auto-moderation/rules":
            self._send(200, AUTOMOD_RULE_JSON)
        elif self.path == "/guilds/templates/abc":
            self._send(200, CREATED_GUILD_JSON)
        elif self.path == "/applications/10/entitlements/12/consume":
            self._send(204)
        elif self.path == "/guilds/1/scheduled-events":
            self._send(200, SCHEDULED_JSON)
        elif self.path == "/channels/2/polls/3/expire":
            self._send(200, POLL_JSON)
        elif self.path == "/webhooks/16/tok?wait=true":
            self._send(200, MESSAGE_JSON)
        elif self.path == "/webhooks/16/empty":
            self._send(204)
        elif self.path == "/webhooks/16/forced":
            self._send(200, MESSAGE_JSON)
        elif self.path == "/webhooks/16/malformed":
            self._send(200, b'{}')
        elif self.path == "/webhooks/16/failure":
            self._send(500, b'{"message":"server error"}')
        elif self.path == "/webhooks/16/multipart?wait=false":
            if self.headers.get("Content-Type") != "multipart/form-data; boundary=diszig":
                self._send(415)
            else:
                self._send(200, MESSAGE_JSON)
        elif self.path == "/webhooks/16/tok?wait=true&thread_id=6":
            self._send(200, MESSAGE_JSON)
        else:
            self._send(404, b'{"message":"Not Found","code":0}')

    def do_PUT(self):
        self._begin()
        self._read_body()
        if self.path == "/guilds/1/bans/1":
            records["ban_reason"] = self.headers.get("X-Audit-Log-Reason")
            self._send(204)
        elif self.path in (
            "/channels/2/messages/3/reactions/ok/@me",
            "/channels/2/messages/pins/3",
            "/guilds/1/members/1/roles/3",
            "/channels/6/thread-members/@me",
        ):
            self._send(204)
        else:
            self._send(404, b'{"message":"Not Found","code":0}')

    def do_PATCH(self):
        self._begin()
        body = self._read_body()
        if self.path == "/channels/2/messages/3":
            records["edited_body"] = json.loads(body)
            self._send(200, EDITED_MESSAGE_JSON)
        elif self.path == "/channels/2":
            self._send(200, b'{"id":"2","type":0,"guild_id":"1","name":"renamed","available_tags":[{"id":"21","name":"bug","moderated":true,"emoji_id":null,"emoji_name":null}]}')
        elif self.path == "/channels/6":
            self._send(200, b'{"id":"6","type":11,"guild_id":"1","name":"thread","parent_id":"5"}')
        elif self.path == "/guilds/1/members/1":
            self._send(
                200,
                b'{"avatar":null,"banner":null,"communication_disabled_until":"2026-01-01T00:05:00Z","flags":0,"joined_at":"2026-01-01T00:00:00Z","nick":"timedout","pending":false,"premium_since":null,"roles":[],"user":{"id":"1","username":"tester","discriminator":"0","public_flags":0,"flags":0,"global_name":null},"mute":false,"deaf":false}',
            )
        elif self.path == "/guilds/1":
            self._send(
                200,
                b'{"id":"1","name":"renamedguild","icon":null,"description":null,"home_header":null,"splash":null,"discovery_splash":null,"features":[],"banner":null,"owner_id":"9","application_id":null,"region":null,"afk_channel_id":null,"afk_timeout":300,"system_channel_id":null,"system_channel_flags":0,"widget_enabled":false,"widget_channel_id":null,"verification_level":0,"roles":[],"default_message_notifications":0,"mfa_level":0,"explicit_content_filter":0,"max_presences":null,"max_members":null,"max_stage_video_channel_users":null,"max_video_channel_users":null,"vanity_url_code":null,"premium_tier":0,"premium_subscription_count":0,"preferred_locale":"en-US","rules_channel_id":null,"safety_alerts_channel_id":null,"public_updates_channel_id":null,"premium_progress_bar_enabled":false,"nsfw":false,"nsfw_level":0,"emojis":[],"stickers":[],"incidents_data":null}',
            )
        elif self.path == "/guilds/1/roles/3":
            self._send(200, EDITED_ROLE_JSON)
        elif self.path == "/guilds/1/soundboard-sounds/8":
            self._send(200, EDITED_SOUND_JSON)
        elif self.path == "/guilds/1/stickers/8":
            self._send(200, EDITED_STICKER_JSON)
        elif self.path == "/stage-instances/2":
            self._send(200, EDITED_STAGE_JSON)
        elif self.path == "/webhooks/16":
            self._send(200, WEBHOOK_EDITED_JSON)
        elif self.path == "/webhooks/16/tok/messages/3":
            self._send(200, EDITED_MESSAGE_JSON)
        elif self.path == "/guilds/1/scheduled-events/15":
            self._send(200, SCHEDULED_JSON)
        elif self.path == "/guilds/1/auto-moderation/rules/20":
            self._send(200, AUTOMOD_RULE_JSON)
        elif self.path == "/guilds/1/channels":
            self._send(204)
        else:
            self._send(404, b'{"message":"Not Found","code":0}')

    def do_DELETE(self):
        self._begin()
        if self.path in (
            "/channels/2/messages/3",
            "/channels/2/messages/3/reactions/ok/@me",
            "/channels/2/messages/pins/3",
            "/guilds/1/members/1/roles/3",
            "/guilds/1/members/1",
            "/guilds/1/bans/1",
            "/channels/6/thread-members/@me",
            "/users/@me/guilds/1",
            "/guilds/1/roles/3",
            "/guilds/1/emojis/8",
            "/guilds/1/stickers/8",
            "/guilds/1/soundboard-sounds/8",
            "/guilds/1/templates/abc",
            "/guilds/1/scheduled-events/15",
            "/guilds/1/auto-moderation/rules/20",
            "/invites/abc",
            "/stage-instances/2",
            "/webhooks/16",
            "/webhooks/16/tok",
            "/guilds/1",
        ):
            self._send(204)
        else:
            self._send(404, b'{"message":"Not Found","code":0}')

    def do_GET(self):
        port = self.server.server_address[1]
        records.setdefault(port, []).append((self.path, self.headers.get("Authorization")))
        if self.path == "/ok":
            self._send(200, b"ok")
        elif self.path == "/redirect":
            self._send(302, location=f"http://127.0.0.1:{records['p1']}/ok")
        elif self.path == "/cross":
            self._send(302, location=f"http://127.0.0.1:{records['p2']}/leak")
        elif self.path == "/empty":
            self._send(204)
        elif self.path == "/retry":
            records.setdefault("retry", 0)
            records["retry"] += 1
            if records["retry"] == 1:
                self._send(500, b"try again")
            else:
                self._send(200, b"ok")
        elif self.path == "/rate":
            records["rate"] = records.get("rate", 0) + 1
            self._send(
                429,
                b'{"retry_after":60,"global":false}',
                headers={
                    "Retry-After": "60",
                    "X-RateLimit-Reset-After": "60",
                    "X-RateLimit-Bucket": "rate-bucket",
                },
            )
        elif self.path == "/leak":
            self._send(200, b"leaked")
        elif self.path == "/users/1":
            self._send(
                200,
                b'{"id":"1","username":"tester","discriminator":"0","public_flags":0,"flags":0,"global_name":null}',
            )
        elif self.path == "/users/@me":
            self._send(
                200,
                b'{"id":"7","username":"owner","discriminator":"0","public_flags":0,"flags":0,"global_name":null}',
            )
        elif self.path == "/channels/2/messages/3":
            self._send(200, MESSAGE_JSON)
        elif self.path == "/guilds/1":
            self._send(
                200,
                b'{"id":"1","name":"testguild","icon":null,"description":null,"home_header":null,"splash":null,"discovery_splash":null,"features":[],"banner":null,"owner_id":"1","application_id":null,"region":null,"afk_channel_id":null,"afk_timeout":300,"system_channel_id":null,"system_channel_flags":0,"widget_enabled":false,"widget_channel_id":null,"verification_level":0,"roles":[],"default_message_notifications":0,"mfa_level":0,"explicit_content_filter":0,"max_presences":null,"max_members":null,"max_stage_video_channel_users":null,"max_video_channel_users":null,"vanity_url_code":null,"premium_tier":0,"premium_subscription_count":0,"preferred_locale":"en-US","rules_channel_id":null,"safety_alerts_channel_id":null,"public_updates_channel_id":null,"premium_progress_bar_enabled":false,"nsfw":false,"nsfw_level":0,"emojis":[],"stickers":[],"incidents_data":null}',
            )
        elif self.path == "/guilds/1/members/1":
            self._send(
                200,
                b'{"avatar":null,"banner":null,"communication_disabled_until":null,"flags":0,"joined_at":"2026-01-01T00:00:00Z","nick":"nickname","pending":false,"premium_since":null,"roles":[],"user":{"id":"1","username":"tester","discriminator":"0","public_flags":0,"flags":0,"global_name":null},"mute":false,"deaf":false}',
            )
        elif self.path == "/guilds/1/roles/3":
            self._send(200, ROLE_JSON)
        elif self.path == "/guilds/1/bans/1":
            self._send(
                200,
                b'{"user":{"id":"1","username":"tester","discriminator":"0","public_flags":0,"flags":0,"global_name":null},"reason":"spam"}',
            )
        elif self.path == "/guilds/1/bans?limit=10":
            self._send(200, BANS_JSON)
        elif self.path == "/guilds/1/vanity-url":
            self._send(200, VANITY_JSON)
        elif self.path == "/guilds/1/auto-moderation/rules":
            self._send(200, AUTOMOD_RULES_JSON)
        elif self.path == "/guilds/1/auto-moderation/rules/20":
            self._send(200, AUTOMOD_RULE_JSON)
        elif self.path == "/guilds/1/audit-logs?limit=10":
            self._send(200, AUDIT_JSON)
        elif self.path == "/soundboard-default-sounds":
            self._send(200, b'{"items":[' + SOUND_JSON + b"]}")
        elif self.path == "/users/@me/guilds?limit=10":
            self._send(200, MY_GUILDS_JSON)
        elif self.path == "/channels/6/thread-members?with_member=false&limit=10":
            self._send(200, THREAD_MEMBERS_JSON)
        elif self.path == "/guilds/1/emojis/8":
            self._send(200, EMOJI_JSON)
        elif self.path == "/guilds/1/soundboard-sounds":
            self._send(200, b'{"items":[' + SOUND_JSON + b"]}")
        elif self.path == "/guilds/1/soundboard-sounds/8":
            self._send(200, SOUND_JSON)
        elif self.path == "/guilds/1/stickers/8":
            self._send(200, STICKER_JSON)
        elif self.path == "/guilds/1/stickers":
            self._send(200, b"[" + STICKER_JSON + b"]")
        elif self.path == "/sticker-packs":
            self._send(200, STICKER_PACKS_JSON)
        elif self.path == "/invites/abc":
            self._send(200, INVITE_JSON)
        elif self.path == "/stage-instances/2":
            self._send(200, STAGE_JSON)
        elif self.path == "/voice/regions":
            self._send(200, VOICE_REGIONS_JSON)
        elif self.path == "/guilds/templates/abc":
            self._send(200, TEMPLATE_JSON)
        elif self.path == "/oauth2/applications/@me":
            self._send(200, APP_JSON)
        elif self.path == "/applications/10":
            self._send(200, APP_TEAM_JSON)
        elif self.path == "/applications/10/entitlements/12":
            self._send(200, ENTITLEMENT_JSON)
        elif self.path == "/applications/10/emojis":
            self._send(200, b'{"items":[' + EMOJI_JSON + b"]}")
        elif self.path == "/applications/10/emojis/8":
            self._send(200, EMOJI_JSON)
        elif self.path == "/applications/10/skus":
            self._send(200, SKUS_JSON)
        elif self.path == "/skus/13/subscriptions/14":
            self._send(200, SUBSCRIPTION_JSON)
        elif self.path == "/guilds/1/scheduled-events/15?with_user_count=true":
            self._send(200, SCHEDULED_JSON)
        elif self.path == "/webhooks/16":
            self._send(200, WEBHOOK_JSON)
        elif self.path == "/webhooks/16/tok":
            self._send(200, WEBHOOK_TOKEN_JSON)
        elif self.path == "/webhooks/16/tok/messages/3":
            self._send(200, MESSAGE_JSON)
        elif self.path == "/channels/2":
            self._send(200, b'{"id":"2","type":0,"guild_id":"1","name":"general"}')
        elif self.path == "/guilds/1/channels":
            self._send(200, b"[]")
        elif self.path == "/global-429":
            self._send(
                429,
                b'{"message":"You are being rate limited.","retry_after":60,"global":true}',
                headers={
                    "Retry-After": "60",
                    "X-RateLimit-Global": "true",
                    "X-RateLimit-Scope": "global",
                },
            )
        elif self.path == "/global-short":
            # Fractional body wait (0.4s) is finer than the whole-second
            # Retry-After header, so the observed pause also proves precedence.
            self._send(
                429,
                b'{"message":"You are being rate limited.","retry_after":0.4,"global":true}',
                headers={
                    "Retry-After": "1",
                    "X-RateLimit-Global": "true",
                    "X-RateLimit-Scope": "global",
                },
            )
        else:
            self._send(404, b"missing")


def start():
    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    return server, server.server_address[1], thread


def run(mode, port):
    result = subprocess.run(
        [str(EXE), mode, str(port)], text=True, capture_output=True, timeout=20
    )
    print(mode, result.returncode, (result.stdout + result.stderr).strip())
    return result


def main():
    subprocess.run([ZIG, "build", "transport-probe"], cwd=ROOT, check=True, capture_output=True)
    server1, p1, t1 = start()
    server2, p2, t2 = start()
    records["p1"] = p1
    records["p2"] = p2
    failures = []
    try:
        records[p1] = []
        result = run("get", p1)
        if result.returncode != 0 or "status=200 body=ok" not in result.stdout:
            failures.append("get")
        if records[p1] != [("/ok", "Bearer abc")]:
            failures.append("get-auth")

        records[p1] = []
        result = run("redirect", p1)
        if result.returncode != 0 or "status=200 body=ok" not in result.stdout:
            failures.append("redirect")
        if [item[1] for item in records[p1]] != ["Bearer abc", "Bearer abc"]:
            failures.append("redirect-auth")

        records[p1] = []
        records[p2] = []
        result = run("cross", p1)
        if result.returncode != 0 or "error=CrossOriginRedirect" not in result.stdout:
            failures.append("cross")
        if records[p2]:
            failures.append("cross-origin-leak")

        records[p1] = []
        result = run("empty", p1)
        if result.returncode != 0 or "status=204 len=0" not in result.stdout:
            failures.append("empty")

        records["retry"] = 0
        result = run("retry", p1)
        if result.returncode != 0 or "status=200 body=ok" not in result.stdout:
            failures.append("retry")
        if records["retry"] != 2:
            failures.append("retry-count")

        records["rate"] = 0
        result = run("rate", p1)
        if result.returncode != 0 or "status=429" not in result.stdout:
            failures.append("rate-wait")
        if "retry=60000" not in result.stdout:
            failures.append("rate-wait-value")
        if records["rate"] != 1:
            failures.append("rate-count")

        records[p1] = []
        result = run("user", p1)
        if result.returncode != 0 or "user=tester" not in result.stdout:
            failures.append("user")
        if records[p1] != [("/users/1", "Bearer abc")]:
            failures.append("user-auth")

        records[p1] = []
        result = run("fetch-message", p1)
        if result.returncode != 0 or "message=hello" not in result.stdout:
            failures.append("message")
        if records[p1] != [("/channels/2/messages/3", "Bearer abc")]:
            failures.append("message-cache")

        records[p1] = []
        result = run("fetch-channel", p1)
        if result.returncode != 0 or "channel=general" not in result.stdout:
            failures.append("channel")
        if records[p1] != [("/channels/2", "Bearer abc")]:
            failures.append("channel-cache")

        records[p1] = []
        result = run("fetch-obfuscated-channel", p1)
        if result.returncode != 0 or "channel=general" not in result.stdout:
            failures.append("obfuscated-channel")
        if records[p1] != [("/guilds/1/channels", "Bearer abc"), ("/channels/2", "Bearer abc")]:
            failures.append("obfuscated-channel-refresh-and-cache")

        records[p1] = []
        result = run("fetch-guild", p1)
        if result.returncode != 0 or "guild=testguild" not in result.stdout:
            failures.append("guild")
        if records[p1] != [("/guilds/1", "Bearer abc")]:
            failures.append("guild-cache")

        records[p1] = []
        result = run("guild-vanity", p1)
        if result.returncode != 0 or "vanity=vanity uses=42" not in result.stdout:
            failures.append("guild-vanity")
        if records[p1] != [
            ("/guilds/1/vanity-url", "Bearer abc"),
            ("/guilds/2/vanity-url", "Bearer abc"),
        ]:
            failures.append("guild-vanity-paths")

        records[p1] = []
        result = run("send-message", p1)
        if result.returncode != 0 or "sent=hello edited=edited" not in result.stdout:
            failures.append("message-write")
        if records[p1] != [
            ("/channels/2/messages", "Bearer abc"),
            ("/channels/2/messages/3", "Bearer abc"),
            ("/channels/2/messages/3", "Bearer abc"),
        ]:
            failures.append("message-write-paths")

        # Explicit authenticated create + edit loopback with both JSON bodies.
        records.pop("sent_body", None)
        records.pop("edited_body", None)
        records[p1] = []
        result = run("message-write", p1)
        if result.returncode != 0 or "sent=hello edited=edited" not in result.stdout:
            failures.append("message-create-edit")
        sent = records.get("sent_body") or {}
        if sent.get("content") != "hello":
            failures.append("message-create-edit-sent-body")
        edited = records.get("edited_body") or {}
        if edited.get("content") != "edited":
            failures.append("message-create-edit-edit-body")
        if records[p1] != [
            ("/channels/2/messages", "Bearer abc"),
            ("/channels/2/messages/3", "Bearer abc"),
        ]:
            failures.append("message-create-edit-paths")

        # A 403 must surface as UnexpectedStatus and must not be retried.
        records[p1] = []
        result = run("message-forbidden", p1)
        if result.returncode != 0 or "error=UnexpectedStatus" not in result.stdout:
            failures.append("message-forbidden")
        if records[p1] != [("/channels/7/messages", "Bearer abc")]:
            failures.append("message-forbidden-no-retry")

        records[p1] = []
        result = run("fetch-message-force", p1)
        if result.returncode != 0 or "force=hello" not in result.stdout:
            failures.append("message-force")
        if records[p1] != [
            ("/channels/2/messages/3", "Bearer abc"),
            ("/channels/2/messages/3", "Bearer abc"),
        ]:
            failures.append("message-force-bypass")

        records[p1] = []
        result = run("fetch-member", p1)
        if result.returncode != 0 or "member=nickname" not in result.stdout:
            failures.append("member")
        if records[p1] != [("/guilds/1/members/1", "Bearer abc")]:
            failures.append("member-cache")

        records[p1] = []
        result = run("reactions", p1)
        if result.returncode != 0 or "reactions=ok" not in result.stdout:
            failures.append("reactions")
        if records[p1] != [
            ("/channels/2/messages/3/reactions/ok/@me", "Bearer abc"),
            ("/channels/2/messages/3/reactions/ok/@me", "Bearer abc"),
        ]:
            failures.append("reactions-paths")

        records[p1] = []
        result = run("pins", p1)
        if result.returncode != 0 or "pins=ok crosspost=hello" not in result.stdout:
            failures.append("pins")
        if records[p1] != [
            ("/channels/2/messages/pins/3", "Bearer abc"),
            ("/channels/2/messages/pins/3", "Bearer abc"),
            ("/channels/2/messages/3/crosspost", "Bearer abc"),
        ]:
            failures.append("pins-paths")

        records.pop("bulk_ids", None)
        records[p1] = []
        result = run("poll-end", p1)
        if result.returncode != 0 or "poll=best? answers=2 votes=3" not in result.stdout:
            failures.append("poll-end")
        if records[p1] != [("/channels/2/polls/3/expire", "Bearer abc")]:
            failures.append("poll-end-path")

        records.pop("bulk_ids", None)
        records[p1] = []
        result = run("current-user", p1)
        if result.returncode != 0 or "me=owner dm=9" not in result.stdout:
            failures.append("current-user")
        if records[p1] != [("/users/@me", "Bearer abc"), ("/users/@me/channels", "Bearer abc")]:
            failures.append("current-user-paths")

        records.pop("bulk_ids", None)
        records[p1] = []
        result = run("current-guilds", p1)
        if result.returncode != 0 or "guilds=1 owner=true perms=2048 feature=COMMUNITY" not in result.stdout:
            failures.append("current-guilds")
        if records[p1] != [("/users/@me/guilds?limit=10", "Bearer abc")]:
            failures.append("current-guilds-path")

        records.pop("sent_body", None)
        records[p1] = []
        result = run("reply", p1)
        if result.returncode != 0 or "reply=hello" not in result.stdout:
            failures.append("reply")
        sent = records.get("sent_body") or {}
        if sent.get("content") != "replying":
            failures.append("reply-content")
        if (sent.get("message_reference") or {}).get("message_id") != "3":
            failures.append("reply-reference")
        if (sent.get("allowed_mentions") or {}).get("parse") != ["users"]:
            failures.append("reply-mentions")
        if records[p1] != [("/channels/2/messages", "Bearer abc")]:
            failures.append("reply-path")

        # Multipart reply with one in-memory attachment. The fixture must see a
        # multipart body carrying payload_json and the first file part.
        records.pop("upload_body", None)
        records.pop("upload_content_type", None)
        records[p1] = []
        result = run("upload", p1)
        if result.returncode != 0 or "upload=ok status=200 message=hello" not in result.stdout:
            failures.append("upload")
        upload_type = records.get("upload_content_type") or ""
        if not upload_type.startswith("multipart/form-data; boundary=DISZIGBOUND"):
            failures.append("upload-content-type")
        upload_body = records.get("upload_body") or b""
        if b'name="payload_json"' not in upload_body:
            failures.append("upload-payload-part")
        if b'"content":"file reply"' not in upload_body:
            failures.append("upload-payload-json")
        if b'"message_reference":{"message_id":"3"}' not in upload_body:
            failures.append("upload-payload-reference")
        if b'name="files[0]"' not in upload_body:
            failures.append("upload-file-part")
        if b"hello file" not in upload_body:
            failures.append("upload-file-bytes")
        if records[p1] != [("/channels/2/messages", "Bearer abc")]:
            failures.append("upload-path")

        records.pop("bulk_ids", None)
        records[p1] = []
        result = run("subscription", p1)
        if result.returncode != 0 or "subscription=14" not in result.stdout:
            failures.append("subscription")
        if records[p1] != [("/skus/13/subscriptions/14", "Bearer abc")]:
            failures.append("subscription-path")

        records.pop("bulk_ids", None)
        records[p1] = []
        result = run("entitlement", p1)
        if result.returncode != 0 or "entitlement=12" not in result.stdout:
            failures.append("entitlement")
        if records[p1] != [("/applications/10/entitlements/12", "Bearer abc"), ("/applications/10/entitlements/12/consume", "Bearer abc")]:
            failures.append("entitlement-paths")

        records.pop("bulk_ids", None)
        records[p1] = []
        result = run("skus", p1)
        if result.returncode != 0 or "skus=1 sku=Premium" not in result.stdout:
            failures.append("skus")
        if records[p1] != [
            ("/applications/10/skus", "Bearer abc"),
            ("/applications/11/skus", "Bearer abc"),
        ]:
            failures.append("skus-paths")

        records.pop("bulk_ids", None)
        records[p1] = []
        result = run("application-emoji", p1)
        if result.returncode != 0 or "application-emojis=1 application-emoji=wave" not in result.stdout:
            failures.append("application-emoji")
        if records[p1] != [
            ("/applications/10/emojis", "Bearer abc"),
            ("/applications/10/emojis/8", "Bearer abc"),
        ]:
            failures.append("application-emoji-paths")

        records.pop("bulk_ids", None)
        records[p1] = []
        result = run("application", p1)
        if result.returncode != 0 or "application=app team=team" not in result.stdout:
            failures.append("application")
        if records[p1] != [
            ("/oauth2/applications/@me", "Bearer abc"),
            ("/applications/10", "Bearer abc"),
            ("/applications/11", "Bearer abc"),
        ]:
            failures.append("application-path")

        records.pop("bulk_ids", None)
        records[p1] = []
        result = run("automod", p1)
        if result.returncode != 0 or "automod=1 rule=spam" not in result.stdout:
            failures.append("automod")
        if records[p1] != [
            ("/guilds/1/auto-moderation/rules", "Bearer abc"),
            ("/guilds/1/auto-moderation/rules/20", "Bearer abc"),
            ("/guilds/1/auto-moderation/rules/21", "Bearer abc"),
            ("/guilds/1/auto-moderation/rules", "Bearer abc"),
            ("/guilds/1/auto-moderation/rules/20", "Bearer abc"),
            ("/guilds/1/auto-moderation/rules/20", "Bearer abc"),
        ]:
            failures.append("automod-paths")

        records.pop("bulk_ids", None)
        records[p1] = []
        result = run("template", p1)
        if result.returncode != 0 or "template=abc" not in result.stdout:
            failures.append("template")
        if records[p1] != [
            ("/guilds/templates/abc", "Bearer abc"),
            ("/guilds/1/templates", "Bearer abc"),
            ("/guilds/1/templates/abc", "Bearer abc"),
        ]:
            failures.append("template-paths")

        records.pop("bulk_ids", None)
        records[p1] = []
        result = run("template-create-guild", p1)
        if result.returncode != 0 or "created-guild=createdguild" not in result.stdout:
            failures.append("template-create-guild")
        if records[p1] != [("/guilds/templates/abc", "Bearer abc")]:
            failures.append("template-create-guild-path")

        records.pop("bulk_ids", None)
        records[p1] = []
        result = run("soundboard", p1)
        if result.returncode != 0 or "sounds=1" not in result.stdout:
            failures.append("soundboard")
        if records[p1] != [
            ("/guilds/1/soundboard-sounds", "Bearer abc"),
            ("/guilds/1/soundboard-sounds/8", "Bearer abc"),
            ("/channels/2/send-soundboard-sound", "Bearer abc"),
        ]:
            failures.append("soundboard-paths")

        records.pop("bulk_ids", None)
        records[p1] = []
        result = run("default-sounds", p1)
        if result.returncode != 0 or "default-sounds=1" not in result.stdout:
            failures.append("default-sounds")
        if records[p1] != [("/soundboard-default-sounds", "Bearer abc")]:
            failures.append("default-sounds-path")

        records.pop("bulk_ids", None)
        records[p1] = []
        result = run("soundboard-manage", p1)
        if result.returncode != 0 or "soundboard-manage=ok" not in result.stdout:
            failures.append("soundboard-manage")
        if records[p1] != [
            ("/guilds/1/soundboard-sounds", "Bearer abc"),
            ("/guilds/1/soundboard-sounds/8", "Bearer abc"),
            ("/guilds/1/soundboard-sounds/8", "Bearer abc"),
        ]:
            failures.append("soundboard-manage-paths")

        records.pop("bulk_ids", None)
        records[p1] = []
        result = run("stickers", p1)
        if result.returncode != 0 or "sticker=party stickers=1" not in result.stdout:
            failures.append("stickers")
        if records[p1] != [
            ("/guilds/1/stickers/8", "Bearer abc"),
            ("/guilds/1/stickers/9", "Bearer abc"),
            ("/guilds/1/stickers", "Bearer abc"),
        ]:
            failures.append("stickers-paths")

        records.pop("bulk_ids", None)
        records[p1] = []
        result = run("sticker-manage", p1)
        if result.returncode != 0 or "sticker-manage=ok packs=1 pack-stickers=1" not in result.stdout:
            failures.append("sticker-manage")
        if records[p1] != [
            ("/guilds/1/stickers", "Bearer abc"),
            ("/guilds/1/stickers/8", "Bearer abc"),
            ("/guilds/1/stickers/8", "Bearer abc"),
            ("/sticker-packs", "Bearer abc"),
        ]:
            failures.append("sticker-manage-paths")

        records.pop("bulk_ids", None)
        records[p1] = []
        result = run("invites", p1)
        if result.returncode != 0 or "invite=abc invite-missing=null" not in result.stdout:
            failures.append("invites")
        if records[p1] != [
            ("/invites/abc", "Bearer abc"),
            ("/invites/missing", "Bearer abc"),
            ("/channels/2/invites", "Bearer abc"),
            ("/invites/abc", "Bearer abc"),
        ]:
            failures.append("invites-paths")

        records.pop("bulk_ids", None)
        records[p1] = []
        result = run("stages", p1)
        if result.returncode != 0 or "stage=talk stage-edited=talk2" not in result.stdout:
            failures.append("stages")
        if records[p1] != [
            ("/stage-instances/2", "Bearer abc"),
            ("/stage-instances/3", "Bearer abc"),
            ("/stage-instances", "Bearer abc"),
            ("/stage-instances/2", "Bearer abc"),
            ("/stage-instances/2", "Bearer abc"),
        ]:
            failures.append("stages-paths")

        records.pop("bulk_ids", None)
        records[p1] = []
        result = run("voice-regions", p1)
        if result.returncode != 0 or "voice-regions=1 region=us-east" not in result.stdout:
            failures.append("voice-regions")
        if records[p1] != [("/voice/regions", "Bearer abc")]:
            failures.append("voice-regions-path")

        records.pop("bulk_ids", None)
        records[p1] = []
        result = run("emoji", p1)
        if result.returncode != 0 or "emoji=wave" not in result.stdout:
            failures.append("emoji")
        if records[p1] != [
            ("/guilds/1/emojis/8", "Bearer abc"),
            ("/guilds/1/emojis", "Bearer abc"),
            ("/guilds/1/emojis/8", "Bearer abc"),
        ]:
            failures.append("emoji-paths")

        records.pop("bulk_ids", None)
        records[p1] = []
        result = run("ban-lookup", p1)
        if result.returncode != 0 or "ban=tester" not in result.stdout:
            failures.append("ban-lookup")
        if records[p1] != [("/guilds/1/bans/1", "Bearer abc"), ("/guilds/1/bans/2", "Bearer abc")]:
            failures.append("ban-lookup-paths")

        records.pop("bulk_ids", None)
        records[p1] = []
        result = run("ban-list", p1)
        if result.returncode != 0 or "bans=1 ban-user=tester" not in result.stdout:
            failures.append("ban-list")
        if records[p1] != [("/guilds/1/bans?limit=10", "Bearer abc")]:
            failures.append("ban-list-path")

        records.pop("bulk_ids", None)
        records[p1] = []
        result = run("audit-log", p1)
        if result.returncode != 0 or "audit=1 audit-user=1" not in result.stdout:
            failures.append("audit-log")
        if records[p1] != [("/guilds/1/audit-logs?limit=10", "Bearer abc")]:
            failures.append("audit-log-path")

        records.pop("bulk_ids", None)
        records[p1] = []
        result = run("roles", p1)
        if result.returncode != 0 or "roles=ok" not in result.stdout:
            failures.append("roles")
        if records[p1] != [
            ("/guilds/1/roles/3", "Bearer abc"),
            ("/guilds/1/roles", "Bearer abc"),
            ("/guilds/1/roles/3", "Bearer abc"),
            ("/guilds/1/roles/3", "Bearer abc"),
        ]:
            failures.append("roles-paths")

        records.pop("bulk_ids", None)
        records[p1] = []
        result = run("guild-manage", p1)
        if result.returncode != 0 or "guild=managed" not in result.stdout:
            failures.append("guild-manage")
        if records[p1] != [("/guilds/1", "Bearer abc"), ("/users/@me/guilds/1", "Bearer abc")]:
            failures.append("guild-manage-paths")

        records.pop("bulk_ids", None)
        records[p1] = []
        result = run("guild-delete", p1)
        if result.returncode != 0 or "guild-delete=ok" not in result.stdout:
            failures.append("guild-delete")
        if records[p1] != [("/guilds/1", "Bearer abc")]:
            failures.append("guild-delete-path")

        records.pop("bulk_ids", None)
        records[p1] = []
        result = run("webhooks", p1)
        if result.returncode != 0 or "webhook=hook" not in result.stdout:
            failures.append("webhooks")
        if records[p1] != [
            ("/webhooks/16", "Bearer abc"),
            ("/webhooks/16/tok", "Bearer abc"),
            ("/webhooks/16/tok?wait=true", "Bearer abc"),
            ("/webhooks/16", "Bearer abc"),
            ("/webhooks/16/tok", "Bearer abc"),
        ]:
            failures.append("webhooks-paths")

        # Token execute with a thread_id query, in addition to the plain wait
        # execute above, must build the documented query and return the message.
        records[p1] = []
        result = run("webhook-responses", p1)
        if result.returncode != 0 or "webhook-responses=ok" not in result.stdout:
            failures.append("webhook-responses")
        if records[p1] != [(path, "Bearer abc") for path in (
            "/webhooks/16/empty", "/webhooks/16/forced", "/webhooks/16/malformed",
            "/webhooks/16/multipart?wait=false",
            "/webhooks/16/failure",
        )]:
            failures.append("webhook-responses-paths-or-retries")
        records[p1].clear()
        result = run("webhook-thread", p1)
        if result.returncode != 0 or "webhook-thread=hello" not in result.stdout:
            failures.append("webhook-thread")
        if records[p1] != [("/webhooks/16/tok?wait=true&thread_id=6", "Bearer abc")]:
            failures.append("webhook-thread-path")

        records.pop("bulk_ids", None)
        records[p1] = []
        result = run("webhook-message", p1)
        if result.returncode != 0 or "webhook-message=edited" not in result.stdout:
            failures.append("webhook-message")
        if records[p1] != [
            ("/webhooks/16/tok/messages/3", "Bearer abc"),
            ("/webhooks/16/tok/messages/3", "Bearer abc"),
            ("/webhooks/16/tok/messages/4", "Bearer abc"),
        ]:
            failures.append("webhook-message-paths")

        records.pop("bulk_ids", None)
        records[p1] = []
        result = run("webhook-manage", p1)
        if result.returncode != 0 or "webhook-manage=hook2" not in result.stdout:
            failures.append("webhook-manage")
        if records[p1] != [
            ("/channels/2/webhooks", "Bearer abc"),
            ("/webhooks/16", "Bearer abc"),
        ]:
            failures.append("webhook-manage-paths")

        records.pop("bulk_ids", None)
        records[p1] = []
        result = run("scheduled", p1)
        if result.returncode != 0 or "scheduled=event" not in result.stdout:
            failures.append("scheduled")
        if records[p1] != [
            ("/guilds/1/scheduled-events/15?with_user_count=true", "Bearer abc"),
            ("/guilds/1/scheduled-events", "Bearer abc"),
            ("/guilds/1/scheduled-events/15", "Bearer abc"),
            ("/guilds/1/scheduled-events/15", "Bearer abc"),
        ]:
            failures.append("scheduled-paths")

        records.pop("bulk_ids", None)
        records[p1] = []
        result = run("forum", p1)
        if result.returncode != 0 or "forum=bug" not in result.stdout:
            failures.append("forum")
        if records[p1] != [("/channels/2", "Bearer abc")]:
            failures.append("forum-path")

        records.pop("bulk_ids", None)
        records[p1] = []
        result = run("threads", p1)
        if result.returncode != 0 or "thread=thread anchor=anchor" not in result.stdout:
            failures.append("threads")
        if records[p1] != [
            ("/channels/5/threads", "Bearer abc"),
            ("/channels/2/messages/3/threads", "Bearer abc"),
            ("/channels/6/thread-members/@me", "Bearer abc"),
            ("/channels/6/thread-members/@me", "Bearer abc"),
            ("/channels/6", "Bearer abc"),
        ]:
            failures.append("threads-paths")

        records.pop("bulk_ids", None)
        records[p1] = []
        result = run("thread-members", p1)
        if result.returncode != 0 or "thread-members=1 member-user=1" not in result.stdout:
            failures.append("thread-members")
        if records[p1] != [("/channels/6/thread-members?with_member=false&limit=10", "Bearer abc")]:
            failures.append("thread-members-path")

        records.pop("bulk_ids", None)
        records[p1] = []
        result = run("edit-channel", p1)
        if result.returncode != 0 or "channel=renamed textlike=true" not in result.stdout:
            failures.append("edit-channel")
        if records[p1] != [("/channels/2", "Bearer abc")]:
            failures.append("edit-channel-path")

        records[p1] = []
        result = run("move-channels", p1)
        if result.returncode != 0 or "moved=ok" not in result.stdout:
            failures.append("move-channels")
        if records[p1] != [("/guilds/1/channels", "Bearer abc")]:
            failures.append("move-channels-path")

        records.pop("bulk_ids", None)
        records.pop("ban_reason", None)
        records[p1] = []
        result = run("moderation", p1)
        if result.returncode != 0 or "moderation=ok" not in result.stdout:
            failures.append("moderation")
        if records.get("ban_reason") != "spam":
            failures.append("moderation-ban-reason")
        if records[p1] != [
            ("/guilds/1/members/1", "Bearer abc"),
            ("/guilds/1/members/1/roles/3", "Bearer abc"),
            ("/guilds/1/members/1/roles/3", "Bearer abc"),
            ("/guilds/1/members/1", "Bearer abc"),
            ("/guilds/1/bans/1", "Bearer abc"),
            ("/guilds/1/bans/1", "Bearer abc"),
            ("/guilds/1/members/1", "Bearer abc"),
        ]:
            failures.append("moderation-paths")

        records.pop("bulk_ids", None)
        records[p1] = []
        result = run("bulk-delete", p1)
        if result.returncode != 0 or "bulk=ok" not in result.stdout:
            failures.append("bulk-delete")
        if records[p1] != [("/channels/2/messages/bulk-delete", "Bearer abc")]:
            failures.append("bulk-delete-paths")
        bulk_ids = records.get("bulk_ids") or []
        if len(bulk_ids) != 2 or bulk_ids[0] == bulk_ids[1]:
            failures.append("bulk-delete-body")

        # A global 429 learned on route A must pause route B. With a bounded
        # admission wait the second request fails closed and is never sent.
        records[p1] = []
        result = run("global-deadline", p1)
        if result.returncode != 0 or "first=429" not in result.stdout:
            failures.append("global-429")
        if "error=DeadlineExceeded" not in result.stdout:
            failures.append("global-deadline")
        if [item[0] for item in records[p1]] != ["/global-429"]:
            failures.append("global-deadline-early")

        # A short global window must delay, then admit, route B; the fractional
        # body wait (0.4s) must win over the 1s header wait.
        records[p1] = []
        result = run("global-wait", p1)
        if result.returncode != 0 or "status=200 body=ok" not in result.stdout:
            failures.append("global-wait")
        if [item[0] for item in records[p1]] != ["/global-short", "/ok"]:
            failures.append("global-wait-order")
        match = re.search(r"waited_ms=(\d+)", result.stdout)
        if not match or not 300 <= int(match.group(1)) <= 950:
            failures.append("global-wait-duration")
    finally:
        for server, thread in ((server1, t1), (server2, t2)):
            server.shutdown()
            server.server_close()
            thread.join(timeout=5)

    if failures:
        print("FAIL:", ", ".join(failures))
        return 1
    print("PASS: REST transport fixture")
    return 0


if __name__ == "__main__":
    sys.exit(main())
