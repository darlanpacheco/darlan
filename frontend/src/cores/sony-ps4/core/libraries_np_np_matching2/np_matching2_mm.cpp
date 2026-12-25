#include "core/libraries_np/np_error.h"
#include "core/libraries_np_np_matching2/np_matching2_mm.h"

namespace Libraries::Np::NpMatching2 {

constexpr s32 OFFLINE = ORBIS_NP_MATCHING2_ERROR_CONTEXT_NOT_STARTED;

bool IsMmClientRunning() { return false; }
void MmContextStart(OrbisNpMatching2ContextId) {}
s32 MmContextStop(OrbisNpMatching2ContextId) { return ORBIS_OK; }
s32 MmSubmitRequest(OrbisNpMatching2ContextId, OrbisNpMatching2RequestId, OrbisNpMatching2Event, MmCommand, const std::vector<u8>&, bool) { return OFFLINE; }
s32 MmCreateJoinRoom(OrbisNpMatching2ContextId, OrbisNpMatching2RequestId, const OrbisNpMatching2CreateJoinRoomRequest&) { return OFFLINE; }
s32 MmCreateJoinRoomA(OrbisNpMatching2ContextId, OrbisNpMatching2RequestId, const OrbisNpMatching2CreateJoinRoomRequestA&) { return OFFLINE; }
s32 MmJoinRoom(OrbisNpMatching2ContextId, OrbisNpMatching2RequestId, const OrbisNpMatching2JoinRoomRequest&) { return OFFLINE; }
s32 MmJoinRoomA(OrbisNpMatching2ContextId, OrbisNpMatching2RequestId, const OrbisNpMatching2JoinRoomRequestA&) { return OFFLINE; }
s32 MmLeaveRoom(OrbisNpMatching2ContextId, OrbisNpMatching2RequestId, const OrbisNpMatching2LeaveRoomRequest&) { return OFFLINE; }
s32 MmGetWorldInfoList(OrbisNpMatching2ContextId, OrbisNpMatching2RequestId, const OrbisNpMatching2GetWorldInfoListRequest&) { return OFFLINE; }
s32 MmSearchRoom(OrbisNpMatching2ContextId, OrbisNpMatching2RequestId, const OrbisNpMatching2SearchRoomRequest&, bool) { return OFFLINE; }
s32 MmGetRoomDataExternalList(OrbisNpMatching2ContextId, OrbisNpMatching2RequestId, const OrbisNpMatching2GetRoomDataExternalListRequest&, bool) { return OFFLINE; }
s32 MmGetRoomMemberDataExternalList(OrbisNpMatching2ContextId, OrbisNpMatching2RequestId, const OrbisNpMatching2GetRoomMemberDataExternalListRequest&, bool) { return OFFLINE; }
s32 MmGetUserInfoList(OrbisNpMatching2ContextId, OrbisNpMatching2RequestId, const OrbisNpMatching2GetUserInfoListRequest&, bool) { return OFFLINE; }
s32 MmSetUserInfo(OrbisNpMatching2ContextId, OrbisNpMatching2RequestId, const OrbisNpMatching2SetUserInfoRequest&) { return OFFLINE; }
s32 MmSendRoomMessage(OrbisNpMatching2ContextId, OrbisNpMatching2RequestId, const OrbisNpMatching2SendRoomMessageRequest&) { return OFFLINE; }
s32 MmSetRoomDataInternal(OrbisNpMatching2ContextId, OrbisNpMatching2RequestId, const OrbisNpMatching2SetRoomDataInternalRequest&) { return OFFLINE; }
s32 MmSetRoomMemberDataInternal(OrbisNpMatching2ContextId, OrbisNpMatching2RequestId, const OrbisNpMatching2SetRoomMemberDataInternalRequest&) { return OFFLINE; }
s32 MmSetRoomDataExternal(OrbisNpMatching2ContextId, OrbisNpMatching2RequestId, const OrbisNpMatching2SetRoomDataExternalRequest&) { return OFFLINE; }
s32 MmKickoutRoomMember(OrbisNpMatching2ContextId, OrbisNpMatching2RequestId, const OrbisNpMatching2KickoutRoomMemberRequest&) { return OFFLINE; }
u32 GetMmServerAddr() { return 0; }
u16 GetMmServerUdpPort() { return 0; }
bool RequestSignalingInfos(std::string_view, u32*, u16*) { return false; }

}
