// SPDX-FileCopyrightText: Copyright 2026 shadPS4 Emulator Project
// SPDX-License-Identifier: GPL-2.0-or-later

#include <algorithm>
#include <cstdio>
#include <cstring>
#include <string>
#include <string_view>
#include <utility>
#include <fmt/format.h>

#include "common/logging/log.h"
#include "common/thread.h"
#include "core/libraries/net/net.h"
#include "core/libraries/np/np_common.h"
#include "core/libraries/np/np_error.h"
#include "core/libraries/np/np_handler/np_handler.h"
#include "core/libraries/np/np_matching2/np_matching2_internal.h"

namespace Libraries::Np::NpMatching2 {

namespace {

u32 IpStringToAddr(std::string_view ip) {
    u32 a, b, c, d;
    if (std::sscanf(std::string(ip).c_str(), "%u.%u.%u.%u", &a, &b, &c, &d) != 4) {
        return 0;
    }
    return a | (b << 8) | (c << 16) | (d << 24);
}

std::string HexPreview(const void* data, size_t size, size_t max_bytes = 32) {
    if (!data || size == 0) {
        return {};
    }

    const auto* bytes = static_cast<const u8*>(data);
    const size_t count = std::min(size, max_bytes);
    std::string out;
    out.reserve(count * 3 + 4);
    for (size_t i = 0; i < count; ++i) {
        char buf[4]{};
        std::snprintf(buf, sizeof(buf), "%02x", bytes[i]);
        if (i != 0) {
            out.push_back(' ');
        }
        out.append(buf);
    }
    if (size > count) {
        out.append(" ...");
    }
    return out;
}

std::string HexPreview(std::string_view data, size_t max_bytes = 32) {
    return HexPreview(data.data(), data.size(), max_bytes);
}

template <typename Reply>
void ReserveExternalRoomPayloadStorage(CallbackPayload& p, const Reply& resp) {
    size_t groups = 0;
    size_t int_attrs = 0;
    size_t bin_attrs = 0;
    size_t bin_buffers = 0;
    size_t owners = 0;

    for (int i = 0; i < resp.rooms_size(); ++i) {
        const auto& r = resp.rooms(i);
        groups += static_cast<size_t>(r.groups_size());
        int_attrs += static_cast<size_t>(r.external_search_int_attrs_size());
        const size_t room_bin_attrs = static_cast<size_t>(r.external_search_bin_attrs_size()) +
                                      static_cast<size_t>(r.external_bin_attrs_size());
        bin_attrs += room_bin_attrs;
        bin_buffers += room_bin_attrs;
        if (!r.owner_npid().empty()) {
            ++owners;
        }
    }

    p.ext_room_groups.reserve(groups);
    p.ext_int_attrs.reserve(int_attrs);
    p.ext_bin_attrs.reserve(bin_attrs);
    p.bin_buffers.reserve(bin_buffers);
    p.ext_owner_npids.reserve(owners);
}

} // namespace


OrbisNpMatching2RoomGroup* FindPayloadGroup(CallbackPayload& p, OrbisNpMatching2RoomGroupId id) {
    for (auto& group : p.room_groups) {
        if (group.id == id) {
            return &group;
        }
    }
    return nullptr;
}















void* BuildGetRoomDataInternalPayload(ContextObject& ctx, CallbackPayload& p,
                                      OrbisNpMatching2RoomId room_id) {
    auto cache = NpHandler::GetInstance().LockMatching2Cache(ctx.ctx_id);
    const auto rc_it = cache->rooms.find(room_id);
    if (rc_it == cache->rooms.end()) {
        return nullptr;
    }
    const RoomCache& rc = rc_it->second;

    p.Reset();

    p.room_groups.clear();
    p.room_groups.reserve(rc.groups.size());
    for (const auto& [gid, g] : rc.groups) {
        p.room_groups.push_back(g);
    }

    p.room_bin_attrs.resize(rc.bin_attrs_internal.size());
    p.bin_buffers.clear();
    p.bin_buffers.reserve(rc.bin_attrs_internal.size());
    for (size_t i = 0; i < rc.bin_attrs_internal.size(); ++i) {
        const auto& src = rc.bin_attrs_internal[i];
        const auto* data = static_cast<const u8*>(src.binAttr.data);
        if (data && src.binAttr.dataSize > 0) {
            p.bin_buffers.emplace_back(data, data + src.binAttr.dataSize);
        } else {
            p.bin_buffers.emplace_back();
        }
        auto& buf = p.bin_buffers.back();
        auto& dst = p.room_bin_attrs[i];
        dst = OrbisNpMatching2RoomBinAttrInternal{};
        dst.lastUpdate = src.lastUpdate;
        dst.binAttr.id = src.binAttr.id;
        dst.binAttr.data = buf.empty() ? nullptr : buf.data();
        dst.binAttr.dataSize = buf.size();
    }

    p.room_data = std::make_unique<OrbisNpMatching2RoomDataInternal>();
    auto& room = *p.room_data;
    room = {};
    room.publicSlots = rc.public_slots;
    room.privateSlots = rc.private_slots;
    room.openPublicSlots = rc.open_public_slots;
    room.openPrivateSlots = rc.open_private_slots;
    room.maxSlot = rc.max_slot;
    room.serverId = rc.server_id;
    room.worldId = rc.world_id;
    room.lobbyId = rc.lobby_id;
    room.roomId = rc.room_id;
    room.passwdSlotMask = rc.passwd_slot_mask;
    room.joinedSlotMask = rc.joined_slot_mask;
    room.flags = rc.flags;
    room.roomGroup = p.room_groups.empty() ? nullptr : p.room_groups.data();
    room.roomGroups = p.room_groups.size();
    room.internalBinAttr = p.room_bin_attrs.empty() ? nullptr : p.room_bin_attrs.data();
    room.internalBinAttrs = p.room_bin_attrs.size();

    p.member_data.clear();
    p.member_data.reserve(rc.members.size());
    for (const auto& [member_id, mc] : rc.members) {
        auto& dst = p.member_data.emplace_back();
        dst = OrbisNpMatching2RoomMemberDataInternal{};
        dst.joinDate = mc.join_date;
        dst.npId = mc.np_id;
        dst.memberId = mc.member_id;
        dst.teamId = mc.team_id;
        dst.natType = mc.nat_type;
        dst.flagAttr = mc.flag_attr;
    }
    for (size_t i = 0; i < p.member_data.size(); ++i) {
        p.member_data[i].next = (i + 1 < p.member_data.size()) ? &p.member_data[i + 1] : nullptr;
    }

    p.create_join_response = std::make_unique<OrbisNpMatching2CreateJoinRoomResponse>();
    auto& out = *p.create_join_response;
    out = OrbisNpMatching2CreateJoinRoomResponse{};
    out.roomData = p.room_data.get();
    out.members.members = p.member_data.empty() ? nullptr : p.member_data.data();
    out.members.membersNum = p.member_data.size();
    for (auto& md : p.member_data) {
        if (md.memberId == ctx.my_member_id) {
            out.members.me = &md;
        }
        if (md.flagAttr & ORBIS_NP_MATCHING2_ROOMMEMBER_FLAG_ATTR_OWNER) {
            out.members.owner = &md;
        }
    }

    p.request_data = p.create_join_response.get();
    return p.request_data;
}

void* BuildGetRoomMemberDataInternalPayload(
    ContextObject& ctx, CallbackPayload& p,
    const OrbisNpMatching2GetRoomMemberDataInternalRequest& request) {
    auto cache = NpHandler::GetInstance().LockMatching2Cache(ctx.ctx_id);
    const auto room_it = cache->rooms.find(request.roomId);
    if (room_it == cache->rooms.end()) {
        return nullptr;
    }
    const RoomCache& room = room_it->second;
    const auto member_it = room.members.find(request.memberId);
    if (member_it == room.members.end()) {
        return nullptr;
    }
    const MemberCache& member = member_it->second;

    p.Reset();
    if (member.group_id != 0) {
        const auto group_it = room.groups.find(member.group_id);
        if (group_it != room.groups.end()) {
            p.room_groups.push_back(group_it->second);
        }
    }
    constexpr OrbisNpMatching2AttributeId attr_id =
        ORBIS_NP_MATCHING2_ROOMMEMBER_BIN_ATTR_INTERNAL_1_ID;
    bool wants_attr = request.attrIdNum == 0;
    for (u64 i = 0; i < request.attrIdNum; ++i) {
        wants_attr |= request.attrId[i] == attr_id;
    }
    if (wants_attr) {
        auto& dst = p.member_bin_attrs.emplace_back();
        dst = {};
        dst.binAttr.id = attr_id;
        const auto bin_it = member.bins.find(attr_id);
        if (bin_it != member.bins.end()) {
            dst.lastUpdate.tick = bin_it->second.update_date;
            if (!bin_it->second.data.empty()) {
                p.bin_buffers.push_back(bin_it->second.data);
                dst.binAttr.data = p.bin_buffers.back().data();
                dst.binAttr.dataSize = p.bin_buffers.back().size();
            }
        }
    }

    if (ctx.a_variant) {
        p.member_data_a.resize(1);
        auto& out_member = p.member_data_a.front();
        out_member = {};
        out_member.joinDateTicks.tick = member.join_date;
        out_member.user.accountId = member.account_id;
        out_member.user.platform = member.platform;
        out_member.onlineId = member.np_id.handle;
        out_member.memberId = member.member_id;
        out_member.teamId = member.team_id;
        out_member.natType = member.nat_type;
        out_member.flags = member.flag_attr;
        out_member.roomGroup = p.room_groups.empty() ? nullptr : p.room_groups.data();
        out_member.roomMemberInternalBinAttr =
            p.member_bin_attrs.empty() ? nullptr : p.member_bin_attrs.data();
        out_member.roomMemberInternalBinAttrs = p.member_bin_attrs.size();

        p.room_member_data_internal_response_a =
            std::make_unique<OrbisNpMatching2GetRoomMemberDataInternalResponseA>();
        p.room_member_data_internal_response_a->roomMemberDataInternal = &out_member;
        p.request_data = p.room_member_data_internal_response_a.get();
        return p.request_data;
    }

    p.member_data.resize(1);
    auto& out_member = p.member_data.front();
    out_member = {};
    out_member.joinDate = member.join_date;
    out_member.npId = member.np_id;
    out_member.memberId = member.member_id;
    out_member.teamId = member.team_id;
    out_member.natType = member.nat_type;
    out_member.flagAttr = member.flag_attr;
    out_member.roomGroup = p.room_groups.empty() ? nullptr : p.room_groups.data();
    out_member.roomMemberBinAttrInternal =
        p.member_bin_attrs.empty() ? nullptr : p.member_bin_attrs.data();
    out_member.roomMemberBinAttrInternalNum = p.member_bin_attrs.size();

    p.room_member_data_internal_response =
        std::make_unique<OrbisNpMatching2GetRoomMemberDataInternalResponse>();
    p.room_member_data_internal_response->roomMemberDataInternal = &out_member;
    p.request_data = p.room_member_data_internal_response.get();
    return p.request_data;
}

void* BuildRoomMessagePayload(CallbackPayload& p, bool a_variant, OrbisNpMatching2CastType castType,
                              const std::vector<OrbisNpMatching2RoomMemberId>& dstMembers,
                              const MemberCache* srcMember, const std::vector<u8>& msg) {
    p.Reset();

    p.room_message_dst = std::make_unique<OrbisNpMatching2RoomMessageDestination>();
    *p.room_message_dst = {};
    if (castType == ORBIS_NP_MATCHING2_CASTTYPE_UNICAST && !dstMembers.empty()) {
        p.room_message_dst->unicastTarget = dstMembers.front();
    } else if (castType == ORBIS_NP_MATCHING2_CASTTYPE_MULTICAST && !dstMembers.empty()) {
        p.room_message_multicast_members = dstMembers;
        p.room_message_dst->multicastTarget.memberId = p.room_message_multicast_members.data();
        p.room_message_dst->multicastTarget.memberIdNum = p.room_message_multicast_members.size();
    }

    p.room_message_data = msg;
    void* msg_ptr = p.room_message_data.empty() ? nullptr : p.room_message_data.data();

    LOG_INFO(Lib_NpMatching2,
             "variant={} cast={} dstN={} srcMember={} srcMid={} "
             "srcAccount={} srcPlatform={} msg={} msgLen={} preview=[{}]",
             a_variant ? "A" : "regular", castType, dstMembers.size(), fmt::ptr(srcMember),
             srcMember ? srcMember->member_id : 0, srcMember ? srcMember->account_id : 0,
             srcMember ? static_cast<s32>(srcMember->platform) : 0, fmt::ptr(msg_ptr), msg.size(),
             HexPreview(msg.data(), msg.size(), 32));

    if (a_variant) {
        p.room_message_info_a = std::make_unique<OrbisNpMatching2RoomMessageInfoA>();
        auto& info = *p.room_message_info_a;
        info = {};
        info.filtered = false;
        info.castType = castType;
        if (srcMember) {
            info.srcMember.accountId = srcMember->account_id;
            info.srcMember.platform = srcMember->platform;
            info.srcMemberOnlineId = srcMember->np_id.handle;
        }
        info.dst = p.room_message_dst.get();
        info.msg = msg_ptr;
        info.msgLen = p.room_message_data.size();
        p.room_message_callback_data = p.room_message_info_a.get();
        LOG_INFO(Lib_NpMatching2,
                 "RoomMessageInfoA: info={} dst={} srcMember={} msg={} "
                 "msgLen={} account={} platform={} onlineId='{}'",
                 fmt::ptr(&info), fmt::ptr(info.dst), fmt::ptr(&info.srcMember), fmt::ptr(info.msg),
                 info.msgLen, info.srcMember.accountId, static_cast<s32>(info.srcMember.platform),
                 srcMember ? std::string_view(srcMember->np_id.handle.data,
                                              strnlen(srcMember->np_id.handle.data,
                                                      Libraries::Np::ORBIS_NP_ONLINEID_MAX_LENGTH))
                           : std::string_view{});
        return p.room_message_callback_data;
    }

    p.room_message_src_npid = std::make_unique<Libraries::Np::OrbisNpId>();
    *p.room_message_src_npid = {};
    if (srcMember) {
        *p.room_message_src_npid = srcMember->np_id;
    }

    p.room_message_info = std::make_unique<OrbisNpMatching2RoomMessageInfo>();
    auto& info = *p.room_message_info;
    info = {};
    info.filtered = false;
    info.castType = castType;
    info.dst = p.room_message_dst.get();
    info.srcMember = p.room_message_src_npid.get();
    info.msg = msg_ptr;
    info.msgLen = static_cast<u32>(p.room_message_data.size());
    p.room_message_callback_data = p.room_message_info.get();
    LOG_DEBUG(Lib_NpMatching2, "Payload: info={} dst={} srcNpId={} msg={} msgLen={} onlineId='{}'",
              fmt::ptr(&info), fmt::ptr(info.dst), fmt::ptr(info.srcMember), fmt::ptr(info.msg),
              info.msgLen,
              srcMember ? std::string_view(srcMember->np_id.handle.data,
                                           strnlen(srcMember->np_id.handle.data,
                                                   Libraries::Np::ORBIS_NP_ONLINEID_MAX_LENGTH))
                        : std::string_view{});
    return p.room_message_callback_data;
}

std::shared_ptr<ContextObject> ContextManager::GetLocked(OrbisNpMatching2ContextId ctx_id) {
    if (ctx_id == 0 || ctx_id > kMaxContexts) {
        return {};
    }
    return m_contexts[ctx_id];
}

s32 ContextManager::CreateContext(const OrbisNpId* owner_np_id, OrbisNpServiceLabel service_label,
                                  OrbisNpMatching2ContextId* out_ctx_id, bool a_variant) {
    if (!out_ctx_id) {
        return ORBIS_NP_MATCHING2_ERROR_INVALID_ARGUMENT;
    }

    std::lock_guard lock(m_mutex);

    OrbisNpMatching2ContextId id = 0;
    for (u32 i = 0; i < kMaxContexts; ++i) {
        const OrbisNpMatching2ContextId candidate =
            static_cast<OrbisNpMatching2ContextId>(((m_next_id - 1 + i) % kMaxContexts) + 1);
        if (!m_contexts[candidate]) {
            id = candidate;
            break;
        }
    }
    if (id == 0) {
        return ORBIS_NP_MATCHING2_ERROR_CONTEXT_MAX;
    }
    m_next_id = static_cast<OrbisNpMatching2ContextId>((id % kMaxContexts) + 1);

    auto ctx = std::make_shared<ContextObject>();
    NpHandler::GetInstance().ResetMatching2Cache(id);
    ctx->ctx_id = id;
    ctx->a_variant = a_variant;
    ctx->service_label = service_label;
    NpHandler::GetInstance().LockMatching2Cache(id)->Reset();
    if (owner_np_id) {
        ctx->owner_np_id = *owner_np_id;
        ctx->online_id = owner_np_id->handle;
    }
    ctx->context_callback = m_pending_context_callback;
    ctx->context_callback_arg = m_pending_context_callback_arg;
    m_contexts[id] = ctx;

    *out_ctx_id = id;
    LOG_INFO(Lib_NpMatching2, "context{} created: id={} online_id={} serviceLabel={:#x}",
             a_variant ? "A" : "", id, ctx->online_id.data, service_label);
    return ORBIS_OK;
}

std::shared_ptr<ContextObject> ContextManager::Get(OrbisNpMatching2ContextId ctx_id) {
    std::lock_guard lock(m_mutex);
    return GetLocked(ctx_id);
}

bool ContextManager::Destroy(OrbisNpMatching2ContextId ctx_id) {
    std::lock_guard lock(m_mutex);
    auto ctx = GetLocked(ctx_id);
    if (!ctx) {
        return false;
    }
    if (ctx->stop_pending) {
        ctx->destroy_pending = true;
        LOG_INFO(Lib_NpMatching2, "context destroy deferred until stop callback: id={}", ctx_id);
        return true;
    }
    NpHandler::GetInstance().ResetMatching2Cache(ctx_id);
    m_contexts[ctx_id].reset();
    LOG_INFO(Lib_NpMatching2, "context destroyed: id={}", ctx_id);
    return true;
}

void ContextManager::CompleteStop(OrbisNpMatching2ContextId ctx_id,
                                  const std::shared_ptr<ContextObject>& expected_context) {
    std::lock_guard lock(m_mutex);
    auto ctx = GetLocked(ctx_id);
    if (!ctx || ctx != expected_context) {
        return;
    }
    ctx->stop_pending = false;
    if (!ctx->destroy_pending) {
        return;
    }
    NpHandler::GetInstance().ResetMatching2Cache(ctx_id);
    m_contexts[ctx_id].reset();
    LOG_INFO(Lib_NpMatching2, "context destroyed after stop callback: id={}", ctx_id);
}

s32 ContextManager::Start(OrbisNpMatching2ContextId ctx_id) {
    std::lock_guard lock(m_mutex);
    auto ctx = GetLocked(ctx_id);
    if (!ctx) {
        return ORBIS_NP_MATCHING2_ERROR_INVALID_CONTEXT_ID;
    }
    if (ctx->started) {
        return ORBIS_NP_MATCHING2_ERROR_CONTEXT_ALREADY_STARTED;
    }
    ctx->started = true;
    ctx->stop_pending = false;
    ctx->destroy_pending = false;
    LOG_INFO(Lib_NpMatching2, "context started: id={}", ctx_id);
    return ORBIS_OK;
}

s32 ContextManager::Stop(OrbisNpMatching2ContextId ctx_id) {
    std::lock_guard lock(m_mutex);
    auto ctx = GetLocked(ctx_id);
    if (!ctx) {
        return ORBIS_NP_MATCHING2_ERROR_INVALID_CONTEXT_ID;
    }
    if (!ctx->started) {
        return ORBIS_NP_MATCHING2_ERROR_CONTEXT_NOT_STARTED;
    }
    ctx->started = false;
    ctx->stop_pending = true;
    LOG_INFO(Lib_NpMatching2, "context stopped: id={}", ctx_id);
    return ORBIS_OK;
}

void ContextManager::ApplyContextCallback(OrbisNpMatching2ContextCallback callback, void* arg) {
    std::lock_guard lock(m_mutex);
    m_pending_context_callback = callback;
    m_pending_context_callback_arg = arg;
    for (u32 id = 1; id <= kMaxContexts; ++id) {
        if (m_contexts[id]) {
            m_contexts[id]->context_callback = callback;
            m_contexts[id]->context_callback_arg = arg;
        }
    }
}

void ContextManager::Reset() {
    std::lock_guard lock(m_mutex);
    m_contexts = {};
    NpHandler::GetInstance().ResetMatching2Caches();
    m_next_id = 1;
    m_pending_context_callback = nullptr;
    m_pending_context_callback_arg = nullptr;
}

OrbisNpMatching2RequestId AllocRequestId() {
    auto& state = NpHandler::GetInstance().GetMatching2State();
    std::lock_guard lock(state.mutex);
    const OrbisNpMatching2RequestId id = state.next_request_id++;
    if (state.next_request_id == 0) {
        state.next_request_id = 1;
    }
    return id;
}

bool IsInitialized() {
    return NpHandler::GetInstance().GetMatching2State().initialized.load();
}

void SetInitialized(bool initialized) {
    NpHandler::GetInstance().GetMatching2State().initialized.store(initialized);
}

void StoreRequestCallback(const std::shared_ptr<ContextObject>& ctx,
                          const OrbisNpMatching2RequestOptParam* requestOpt) {
    ctx->per_request_callback = nullptr;
    ctx->per_request_callback_arg = nullptr;
    if (requestOpt && requestOpt->callback) {
        ctx->per_request_callback = requestOpt->callback;
        ctx->per_request_callback_arg = requestOpt->arg;
    }
}

RequestCallbackInfo ConsumeRequestCallback(const std::shared_ptr<ContextObject>& ctx) {
    RequestCallbackInfo cb{};
    if (ctx->per_request_callback) {
        cb.callback = ctx->per_request_callback;
        cb.arg = ctx->per_request_callback_arg;
        ctx->per_request_callback = nullptr;
        ctx->per_request_callback_arg = nullptr;
        return cb;
    }

    cb.callback = ctx->default_request_callback;
    cb.arg = ctx->default_request_callback_arg;
    return cb;
}

namespace {

std::string CallbackOnlineId(const Libraries::Np::OrbisNpId& npid) {
    return std::string(npid.handle.data, strnlen(npid.handle.data, ORBIS_NP_ONLINEID_MAX_LENGTH));
}

template <typename T>
void LogCallbackObject(std::string_view label, const T* object) {
    if (!object) {
        return;
    }
    LOG_INFO(Lib_NpMatching2, "Callback payload {}: ptr={} size={:#x} raw={}", label,
             fmt::ptr(object), sizeof(T), HexPreview(object, sizeof(T), sizeof(T)));
}

bool IsCreateJoinRequestEvent(OrbisNpMatching2Event event) {
    return event == ORBIS_NP_MATCHING2_REQUEST_EVENT_CREATE_JOIN_ROOM ||
           event == ORBIS_NP_MATCHING2_REQUEST_EVENT_JOIN_ROOM ||
           event == ORBIS_NP_MATCHING2_REQUEST_EVENT_CREATE_JOIN_ROOM_A ||
           event == ORBIS_NP_MATCHING2_REQUEST_EVENT_JOIN_ROOM_A;
}

bool IsMemberJoinedEvent(OrbisNpMatching2Event event) {
    return event == ORBIS_NP_MATCHING2_ROOM_EVENT_MEMBER_JOINED ||
           event == ORBIS_NP_MATCHING2_ROOM_EVENT_MEMBER_JOINED_A;
}

void LogCreateJoinCallbackPayload(const PendingEvent& ev) {
    if (!IsCreateJoinRequestEvent(ev.req_event) || !ev.payload_owner) {
        return;
    }

    const CallbackPayload& payload = *ev.payload_owner;
    LOG_DEBUG(Lib_NpMatching2,
              "Callback create/join payload begin: ctx={} reqId={} event={:#x} data={} "
              "normal_members={} a_members={}",
              ev.ctx_id, ev.req_id, static_cast<u16>(ev.req_event), fmt::ptr(ev.request_data),
              payload.member_data.size(), payload.member_data_a.size());
    LogCallbackObject("create_join_response", payload.create_join_response.get());
    LogCallbackObject("create_join_response_a", payload.create_join_response_a.get());
    LogCallbackObject("room_data", payload.room_data.get());
    for (size_t i = 0; i < payload.member_data.size(); ++i) {
        const auto& member = payload.member_data[i];
        LOG_DEBUG(Lib_NpMatching2,
                  "Callback payload member[{}]: ptr={} size={:#x} npid='{}' npid_raw={} raw={}", i,
                  fmt::ptr(&member), sizeof(member), CallbackOnlineId(member.npId),
                  HexPreview(&member.npId, sizeof(member.npId), sizeof(member.npId)),
                  HexPreview(&member, sizeof(member), sizeof(member)));
    }
    for (size_t i = 0; i < payload.member_data_a.size(); ++i) {
        const auto& member = payload.member_data_a[i];
        LOG_DEBUG(Lib_NpMatching2, "Callback payload member_a[{}]: ptr={} size={:#x} raw={}", i,
                  fmt::ptr(&member), sizeof(member),
                  HexPreview(&member, sizeof(member), sizeof(member)));
    }
    LOG_DEBUG(Lib_NpMatching2, "Callback create/join payload end: ctx={} reqId={} event={:#x}",
              ev.ctx_id, ev.req_id, static_cast<u16>(ev.req_event));
}

void LogMemberJoinedCallbackPayload(const PendingEvent& ev) {
    if (!IsMemberJoinedEvent(ev.room_event) || !ev.payload_owner) {
        return;
    }

    const CallbackPayload& payload = *ev.payload_owner;
    LOG_DEBUG(Lib_NpMatching2,
              "Callback member-joined payload begin: ctx={} room={} event={:#x} data={}", ev.ctx_id,
              ev.room_id, static_cast<u16>(ev.room_event), fmt::ptr(ev.room_event_data));
    LogCallbackObject("room_member_update", payload.room_member_update.get());
    LogCallbackObject("room_member_update_a", payload.room_member_update_a.get());
    if (payload.event_member) {
        const auto& member = *payload.event_member;
        LOG_DEBUG(Lib_NpMatching2,
                  "Callback payload joined_member: ptr={} size={:#x} npid='{}' npid_raw={} raw={}",
                  fmt::ptr(&member), sizeof(member), CallbackOnlineId(member.npId),
                  HexPreview(&member.npId, sizeof(member.npId), sizeof(member.npId)),
                  HexPreview(&member, sizeof(member), sizeof(member)));
    }
    LogCallbackObject("joined_member_a", payload.event_member_a.get());
    LOG_DEBUG(Lib_NpMatching2, "Callback member-joined payload end: ctx={} room={} event={:#x}",
              ev.ctx_id, ev.room_id, static_cast<u16>(ev.room_event));
}

void FireEvent(const PendingEvent& ev) {
    const auto& ctx = ev.context_owner;
    if (!ctx) {
        LOG_WARNING(Lib_NpMatching2, "type={} dropped: ctx={} not found", static_cast<int>(ev.type),
                    ev.ctx_id);
        return;
    }
    switch (ev.type) {
    case PendingEvent::CONTEXT_CB:
        if (ctx->context_callback) {
            LOG_INFO(Lib_NpMatching2, "callback CONTEXT ctx={} event={:#x} cause={} err={:#x}",
                     ev.ctx_id, static_cast<u16>(ev.ctx_event), static_cast<u8>(ev.ctx_event_cause),
                     ev.error_code);
            ctx->context_callback(ev.ctx_id, ev.ctx_event, ev.ctx_event_cause, ev.error_code,
                                  ctx->context_callback_arg);
        } else {
            LOG_WARNING(Lib_NpMatching2, "callback CONTEXT ctx={} event={:#x} SKIPPED: no callback",
                        ev.ctx_id, static_cast<u16>(ev.ctx_event));
        }
        if (ev.ctx_event == ORBIS_NP_MATCHING2_CONTEXT_EVENT_STOPPED) {
            NpHandler::GetInstance().GetMatching2ContextManager().CompleteStop(ev.ctx_id, ctx);
        }
        break;
    case PendingEvent::REQUEST_CB:
        if (ev.request_cb) {
            LOG_INFO(Lib_NpMatching2,
                     "callback REQUEST ctx={} reqId={} event={:#x} err={:#x} data={}", ev.ctx_id,
                     ev.req_id, static_cast<u16>(ev.req_event), ev.error_code,
                     fmt::ptr(ev.request_data));
            LogCreateJoinCallbackPayload(ev);
            ev.request_cb(ev.ctx_id, ev.req_id, ev.req_event, ev.error_code, ev.request_data,
                          ev.request_cb_arg);
        } else {
            LOG_WARNING(Lib_NpMatching2,
                        "callback REQUEST ctx={} reqId={} event={:#x} SKIPPED: no callback",
                        ev.ctx_id, ev.req_id, static_cast<u16>(ev.req_event));
        }
        break;
    case PendingEvent::SIGNALING_CB:
        if (ctx->signaling_callback) {
            LOG_INFO(Lib_NpMatching2,
                     "callback SIGNALING ctx={} room={} member={} event={:#x} err={:#x}", ev.ctx_id,
                     ev.room_id, ev.member_id, static_cast<u16>(ev.sig_event), ev.error_code);
            ctx->signaling_callback(ev.ctx_id, ev.room_id, ev.member_id, ev.sig_event,
                                    ev.error_code, ctx->signaling_callback_arg);
        } else {
            LOG_WARNING(Lib_NpMatching2,
                        "callback SIGNALING ctx={} room={} event={:#x} SKIPPED: no callback",
                        ev.ctx_id, ev.room_id, static_cast<u16>(ev.sig_event));
        }
        break;
    case PendingEvent::ROOM_EVENT_CB:
        if (ctx->room_event_callback) {
            LOG_INFO(Lib_NpMatching2, "callback ROOM_EVENT ctx={} room={} event={:#x} data={}",
                     ev.ctx_id, ev.room_id, static_cast<u16>(ev.room_event),
                     fmt::ptr(ev.room_event_data));
            LogMemberJoinedCallbackPayload(ev);
            ctx->room_event_callback(ev.ctx_id, ev.room_id, ev.room_event, ev.room_event_data,
                                     ctx->room_event_callback_arg);
        } else {
            LOG_WARNING(Lib_NpMatching2,
                        "callback ROOM_EVENT ctx={} room={} event={:#x} SKIPPED: no callback",
                        ev.ctx_id, ev.room_id, static_cast<u16>(ev.room_event));
        }
        break;
    case PendingEvent::LOBBY_EVENT_CB:
        if (ctx->lobby_event_callback) {
            LOG_INFO(Lib_NpMatching2, "callback LOBBY_EVENT ctx={} lobby={} event={:#x} data={}",
                     ev.ctx_id, ev.lobby_id, static_cast<u16>(ev.lobby_event),
                     fmt::ptr(ev.lobby_event_data));
            ctx->lobby_event_callback(ev.ctx_id, ev.lobby_id, ev.lobby_event, ev.lobby_event_data,
                                      ctx->lobby_event_callback_arg);
        } else {
            LOG_WARNING(Lib_NpMatching2,
                        "callback LOBBY_EVENT ctx={} lobby={} event={:#x} SKIPPED: no callback",
                        ev.ctx_id, ev.lobby_id, static_cast<u16>(ev.lobby_event));
        }
        break;
    case PendingEvent::LOBBY_MESSAGE_CB:
        if (ctx->lobby_message_callback) {
            LOG_INFO(Lib_NpMatching2, "callback LOBBY_MESSAGE ctx={} lobby={} src={} event={:#x}",
                     ev.ctx_id, ev.lobby_id, ev.src_member_id, static_cast<u16>(ev.msg_event));
            ctx->lobby_message_callback(ev.ctx_id, ev.lobby_id, ev.src_member_id, ev.msg_event,
                                        ev.message_data, ctx->lobby_message_callback_arg);
        } else {
            LOG_WARNING(Lib_NpMatching2,
                        "callback LOBBY_MESSAGE ctx={} lobby={} SKIPPED: no callback", ev.ctx_id,
                        ev.lobby_id);
        }
        break;
    case PendingEvent::ROOM_MESSAGE_CB:
        if (ctx->room_message_callback) {
            LOG_INFO(Lib_NpMatching2,
                     "callback ROOM_MESSAGE ctx={} room={} src={} event={:#x} cb={} data={} "
                     "userdata={} aVariant={}",
                     ev.ctx_id, ev.room_id, ev.src_member_id, static_cast<u16>(ev.msg_event),
                     fmt::ptr(ctx->room_message_callback), fmt::ptr(ev.message_data),
                     fmt::ptr(ctx->room_message_callback_arg), ctx->a_variant);
            if (ctx->a_variant && ev.message_data) {
                const auto* info =
                    static_cast<const OrbisNpMatching2RoomMessageInfoA*>(ev.message_data);
                LOG_DEBUG(Lib_NpMatching2,
                          "callback ROOM_MESSAGE_A data: filtered={} cast={} dst={} srcMember={} "
                          "msg={} msgLen={}",
                          info->filtered, info->castType, fmt::ptr(info->dst),
                          fmt::ptr(&info->srcMember), fmt::ptr(info->msg), info->msgLen);
            } else if (ev.message_data) {
                const auto* info =
                    static_cast<const OrbisNpMatching2RoomMessageInfo*>(ev.message_data);
                LOG_DEBUG(Lib_NpMatching2,
                          "callback ROOM_MESSAGE data: filtered={} cast={} dst={} srcNpId={} "
                          "msg={} msgLen={}",
                          info->filtered, info->castType, fmt::ptr(info->dst),
                          fmt::ptr(info->srcMember), fmt::ptr(info->msg), info->msgLen);
            }
            ctx->room_message_callback(ev.ctx_id, ev.room_id, ev.src_member_id, ev.msg_event,
                                       ev.message_data, ctx->room_message_callback_arg);
        } else {
            LOG_WARNING(Lib_NpMatching2,
                        "callback ROOM_MESSAGE ctx={} room={} SKIPPED: no callback", ev.ctx_id,
                        ev.room_id);
        }
        break;
    }
}

} // namespace

DispatchHold::DispatchHold() {
    auto& state = NpHandler::GetInstance().GetMatching2State();
    std::scoped_lock lock(state.queue_mutex);
    ++state.dispatch_holds;
}

DispatchHold::~DispatchHold() {
    auto& state = NpHandler::GetInstance().GetMatching2State();
    {
        std::scoped_lock lock(state.queue_mutex);
        --state.dispatch_holds;
    }
    state.queue_cv.notify_all();
}

PS4_SYSV_ABI void* EventDispatcherThreadMain(void*) {
    Common::SetCurrentThreadName("Matching2:Dispatch");
    auto& state = NpHandler::GetInstance().GetMatching2State();
    std::unique_lock lock(state.queue_mutex);
    while (state.dispatch_running.load()) {
        if (state.dispatch_holds > 0) {
            state.queue_cv.wait(lock);
            continue;
        }
        const auto now = std::chrono::steady_clock::now();

        std::vector<PendingEvent> ready;
        auto nearest = std::chrono::steady_clock::time_point::max();
        for (auto it = state.pending_events.begin(); it != state.pending_events.end();) {
            if (it->fire_at <= now) {
                ready.push_back(std::move(*it));
                it = state.pending_events.erase(it);
            } else {
                nearest = std::min(nearest, it->fire_at);
                ++it;
            }
        }

        if (!ready.empty()) {
            lock.unlock();
            for (const PendingEvent& ev : ready) {
                FireEvent(ev);
            }
            lock.lock();
            continue;
        }

        if (nearest == std::chrono::steady_clock::time_point::max()) {
            state.queue_cv.wait(lock);
        } else {
            state.queue_cv.wait_until(lock, nearest);
        }
    }
    return nullptr;
}

void InitEventDispatcher() {
    auto& state = NpHandler::GetInstance().GetMatching2State();
    if (state.dispatch_running.exchange(true)) {
        return;
    }
    const s32 rc = NpCommon::sceNpCreateThread(
        &state.dispatch_thread, EventDispatcherThreadMain, nullptr,
        Libraries::Kernel::ORBIS_KERNEL_PRIO_FIFO_DEFAULT,
        ORBIS_NP_MATCHING2_THREAD_STACK_SIZE_DEFAULT, 0, "SceNpMatching2Ex");
    if (rc < 0) {
        LOG_ERROR(Lib_NpMatching2, "failed to create event dispatcher thread: {:#x}", rc);
        state.dispatch_running.store(false);
        state.dispatch_thread = nullptr;
        return;
    }
    LOG_INFO(Lib_NpMatching2, "event dispatcher thread created");
}

void TermEventDispatcher() {
    auto& state = NpHandler::GetInstance().GetMatching2State();
    if (!state.dispatch_running.exchange(false)) {
        return;
    }
    state.queue_cv.notify_all();
    if (state.dispatch_thread) {
        NpCommon::sceNpJoinThread(state.dispatch_thread, nullptr);
        state.dispatch_thread = nullptr;
    }
    std::lock_guard lock(state.queue_mutex);
    state.pending_events.clear();
}

void ScheduleEvent(PendingEvent ev) {
    if (!ev.context_owner) {
        LOG_WARNING(Lib_NpMatching2, "type={} dropped: ctx={} not found", static_cast<int>(ev.type),
                    ev.ctx_id);
        return;
    }
    auto& state = NpHandler::GetInstance().GetMatching2State();
    {
        std::lock_guard lock(state.queue_mutex);
        state.pending_events.push_back(std::move(ev));
    }
    state.queue_cv.notify_all();
}

} // namespace Libraries::Np::NpMatching2
