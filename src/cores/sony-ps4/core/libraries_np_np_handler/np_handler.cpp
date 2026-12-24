#include <algorithm>
#include "common/logging/log.h"
#include "core/libraries_np/np_error.h"
#include "core/libraries_np_np_handler/np_handler.h"
#include "core/libraries_np_np_matching2/np_matching2_internal.h"

namespace Libraries::Np {

constexpr s32 OFFLINE = ORBIS_NP_ERROR_SIGNED_OUT;

NpHandler::NpHandler()
    : m_matching2_contexts(
          std::unique_ptr<NpMatching2::ContextManager>(new NpMatching2::ContextManager())),
      m_matching2_state(std::make_unique<NpMatching2::NpMatching2State>()) {}

NpHandler::~NpHandler() = default;

NpHandler& NpHandler::GetInstance() {
    static NpHandler s_instance;
    return s_instance;
}

NpMatching2::ContextManager& NpHandler::GetMatching2ContextManager() {
    return *m_matching2_contexts;
}

NpMatching2::NpMatching2State& NpHandler::GetMatching2State() {
    return *m_matching2_state;
}

NpHandler::Matching2CacheGuard NpHandler::LockMatching2Cache(
    NpMatching2::OrbisNpMatching2ContextId ctx_id) {
    std::shared_ptr<NpMatching2::Matching2ContextCache> cache;
    {
        std::lock_guard lock(m_mutex_matching2_cache);
        auto& entry = m_matching2_cache[ctx_id];
        if (!entry) {
            entry = std::make_shared<NpMatching2::Matching2ContextCache>();
        }
        cache = entry;
    }
    return Matching2CacheGuard(std::move(cache));
}

void NpHandler::ResetMatching2Cache(NpMatching2::OrbisNpMatching2ContextId ctx_id) {
    std::lock_guard lock(m_mutex_matching2_cache);
    m_matching2_cache.erase(ctx_id);
}

void NpHandler::ResetMatching2Caches() {
    std::lock_guard lock(m_mutex_matching2_cache);
    m_matching2_cache.clear();
}

void NpHandler::Initialize() {}
void NpHandler::Shutdown() {}
void NpHandler::OnUserLoggedIn(s32) {}
void NpHandler::OnUserLoggedOut(s32) {}
bool NpHandler::IsPsnSignedIn(s32) const { return false; }
bool NpHandler::IsAnySignedIn() const { return false; }
void NpHandler::SetAppearOffline(bool enable) { m_appear_offline = enable; }
OrbisNpId NpHandler::GetNpId(s32) const { return {}; }
OrbisNpOnlineId NpHandler::GetOnlineId(s32) const { return {}; }
std::string NpHandler::GetAvatarUrl(s32) const { return {}; }
NpHandler::ProfileCard NpHandler::FetchProfileCard(s32, const std::string&) const { return {}; }
bool NpHandler::SendGriefReport(s32, const std::string&, const std::vector<std::string>&) const { return false; }
OrbisNpAccountId NpHandler::GetAccountId(s32) const { return 0; }
std::string NpHandler::GetBearerToken(s32) const { return {}; }
s32 NpHandler::RequestAuthorizationCode(s32, const std::string&, const std::string&, std::shared_ptr<NpAuth::AuthRequestCtx>) { return OFFLINE; }
bool NpHandler::SendSessionInvitation(s32, const std::string&, const std::vector<std::string>&, const std::string&) { return false; }
void NpHandler::PostSessionInvitationEvent(s32, const std::string&, const std::string&, const std::string&, const std::string&, OrbisNpAccountId) {}
std::vector<NpHandler::PendingInvitation> NpHandler::GetPendingInvitations(s32) const { return {}; }
bool NpHandler::AcceptSessionInvitation(s32, const std::string&) { return false; }
void NpHandler::DeclineSessionInvitation(s32, const std::string&) {}
NpHandler::GameCustomDataResult NpHandler::SendGameCustomData(s32, const GameCustomDataToSend&) { return {}; }
NpHandler::GameCustomDataResult NpHandler::ListReceivedGameCustomData(s32, const std::string&, std::vector<ReceivedGameCustomData>& out) { out.clear(); return {}; }
void NpHandler::PostGameCustomDataEvent(s32, s64) {}
u32 NpHandler::GetLocalIpAddr(s32) const { return 0; }
s32 NpHandler::GetUserIdByAccountId(u64) const { return -1; }
s32 NpHandler::GetUserIdByOnlineId(const OrbisNpOnlineId&) const { return -1; }

void NpHandler::ResolveOnlineId(s32, const std::string&, std::function<void(s32, u64, const std::string&)> on_result) {
    if (on_result) {
        on_result(OFFLINE, 0, {});
    }
}

u32 NpHandler::GetNumFriends(s32) const { return 0; }
std::optional<std::string> NpHandler::GetFriendNpid(s32, u32) const { return std::nullopt; }
std::vector<s32> NpHandler::GetConnectedUsers() const { return {}; }
NpHandler::FriendListSnapshot NpHandler::GetFriendList(s32) const { return {}; }
s32 NpHandler::SendFriendRequest(s32, const std::string&) { return OFFLINE; }
s32 NpHandler::RemoveFriend(s32, const std::string&) { return OFFLINE; }
s32 NpHandler::BlockUser(s32, const std::string&) { return OFFLINE; }
s32 NpHandler::UnblockUser(s32, const std::string&) { return OFFLINE; }
void NpHandler::ReportTrophyUnlock(s32, s32, s32, u64) {}
void NpHandler::SyncTrophies(s32, s32, const std::vector<std::pair<s32, u64>>&, std::function<void(const std::vector<std::pair<s32, u64>>&)>) {}

s32 NpHandler::RecordScore(s32, s32, u32, s32, s64, const char*, size_t, const u8*, size_t, u64, std::shared_ptr<NpScore::ScoreRequestCtx>) { return OFFLINE; }
s32 NpHandler::RecordGameData(s32, s32, u32, s32, s64, const u8*, size_t, std::shared_ptr<NpScore::ScoreRequestCtx>) { return OFFLINE; }
s32 NpHandler::GetGameData(s32, s32, u32, const std::string&, s32, void*, u64, u64*, std::shared_ptr<NpScore::ScoreRequestCtx>) { return OFFLINE; }
s32 NpHandler::GetGameDataByAccountId(s32, s32, u32, u64, s32, void*, u64, u64*, std::shared_ptr<NpScore::ScoreRequestCtx>) { return OFFLINE; }
s32 NpHandler::GetBoardInfo(s32, s32, u32, NpScore::OrbisNpScoreBoardInfo*, std::shared_ptr<NpScore::ScoreRequestCtx>) { return OFFLINE; }
s32 NpHandler::GetRankingByNpId(s32, s32, u32, const std::vector<std::string>&, const std::vector<s32>&, NpScore::OrbisNpScorePlayerRankData*, NpScore::OrbisNpScoreComment*, NpScore::OrbisNpScoreGameInfo*, Libraries::Rtc::OrbisRtcTick*, u32*, std::shared_ptr<NpScore::ScoreRequestCtx>) { return OFFLINE; }
s32 NpHandler::GetRankingByRange(s32, s32, u32, u32, u32, NpScore::OrbisNpScoreRankData*, NpScore::OrbisNpScoreComment*, NpScore::OrbisNpScoreGameInfo*, Libraries::Rtc::OrbisRtcTick*, u32*, std::shared_ptr<NpScore::ScoreRequestCtx>) { return OFFLINE; }
s32 NpHandler::GetRankingByRangeA(s32, s32, u32, u32, u32, NpScore::OrbisNpScoreRankDataA*, NpScore::OrbisNpScoreComment*, NpScore::OrbisNpScoreGameInfo*, Libraries::Rtc::OrbisRtcTick*, u32*, std::shared_ptr<NpScore::ScoreRequestCtx>) { return OFFLINE; }
s32 NpHandler::GetRankingByAccountId(s32, s32, u32, const std::vector<u64>&, const std::vector<s32>&, NpScore::OrbisNpScorePlayerRankDataA*, NpScore::OrbisNpScoreComment*, NpScore::OrbisNpScoreGameInfo*, Libraries::Rtc::OrbisRtcTick*, u32*, std::shared_ptr<NpScore::ScoreRequestCtx>) { return OFFLINE; }
s32 NpHandler::GetFriendsRanking(s32, s32, u32, bool, u32, u32, NpScore::OrbisNpScoreRankData*, NpScore::OrbisNpScoreComment*, NpScore::OrbisNpScoreGameInfo*, Libraries::Rtc::OrbisRtcTick*, u32*, std::shared_ptr<NpScore::ScoreRequestCtx>) { return OFFLINE; }
s32 NpHandler::GetFriendsRankingA(s32, s32, u32, bool, u32, u32, NpScore::OrbisNpScoreRankDataA*, NpScore::OrbisNpScoreComment*, NpScore::OrbisNpScoreGameInfo*, Libraries::Rtc::OrbisRtcTick*, u32*, std::shared_ptr<NpScore::ScoreRequestCtx>) { return OFFLINE; }

s32 NpHandler::TusGetMultiSlotVariable(s32, s32, const std::string&, const std::string&, const std::vector<s32>&, NpTus::OrbisNpTusVariable*, u64, std::shared_ptr<NpTus::TusRequestCtx>, NpTus::OrbisNpTusVariableA*, s64, NpTus::OrbisNpTusVariableForCrossSave*) { return OFFLINE; }
s32 NpHandler::TusSetMultiSlotVariable(s32, s32, const std::string&, const std::string&, const std::vector<s32>&, const std::vector<s64>&, std::shared_ptr<NpTus::TusRequestCtx>, s64) { return OFFLINE; }
s32 NpHandler::TssGetData(s32, s32, s32, bool, u64, bool, u64, bool, s32, u64, NpTus::OrbisNpTssDataStatus*, void*, u64, std::shared_ptr<NpTus::TusRequestCtx>, u64*) { return OFFLINE; }
s32 NpHandler::TusGetData(s32, s32, const std::string&, const std::string&, s64, s32, NpTus::OrbisNpTusDataStatusA*, u64, void*, u64, u64, std::shared_ptr<NpTus::TusRequestCtx>, NpTus::OrbisNpTusDataStatus*, NpTus::OrbisNpTusDataStatusForCrossSave*) { return OFFLINE; }
s32 NpHandler::TusDeleteMultiSlotData(s32, s32, const std::string&, const std::string&, s64, const std::vector<s32>&, std::shared_ptr<NpTus::TusRequestCtx>) { return OFFLINE; }
s32 NpHandler::TusDeleteMultiSlotVariable(s32, s32, const std::string&, const std::string&, s64, const std::vector<s32>&, std::shared_ptr<NpTus::TusRequestCtx>) { return OFFLINE; }
s32 NpHandler::TusGetMultiUserDataStatus(s32, s32, s32, const std::vector<std::string>&, const std::vector<std::string>&, const std::vector<s64>&, NpTus::OrbisNpTusDataStatus*, NpTus::OrbisNpTusDataStatusA*, u64, std::shared_ptr<NpTus::TusRequestCtx>, NpTus::OrbisNpTusDataStatusForCrossSave*) { return OFFLINE; }
s32 NpHandler::TusGetMultiUserVariable(s32, s32, s32, const std::vector<std::string>&, const std::vector<std::string>&, const std::vector<s64>&, NpTus::OrbisNpTusVariable*, NpTus::OrbisNpTusVariableA*, u64, std::shared_ptr<NpTus::TusRequestCtx>, NpTus::OrbisNpTusVariableForCrossSave*) { return OFFLINE; }
s32 NpHandler::TusTryAndSetVariable(s32, s32, const std::string&, const std::string&, s64, s32, s32, s64, bool, s64, bool, s64, const std::string&, bool, u64, NpTus::OrbisNpTusVariable*, NpTus::OrbisNpTusVariableA*, std::shared_ptr<NpTus::TusRequestCtx>, NpTus::OrbisNpTusVariableForCrossSave*) { return OFFLINE; }
s32 NpHandler::TusAddAndGetVariable(s32, s32, const std::string&, const std::string&, s64, s32, s64, bool, s64, const std::string&, bool, u64, NpTus::OrbisNpTusVariable*, NpTus::OrbisNpTusVariableA*, std::shared_ptr<NpTus::TusRequestCtx>, NpTus::OrbisNpTusVariableForCrossSave*) { return OFFLINE; }
s32 NpHandler::TusGetFriendsDataStatus(s32, s32, s32, bool, s32, u32, NpTus::OrbisNpTusDataStatus*, NpTus::OrbisNpTusDataStatusA*, u64, std::shared_ptr<NpTus::TusRequestCtx>, u32, u32*, NpTus::OrbisNpTusDataStatusForCrossSave*) { return OFFLINE; }
s32 NpHandler::TusGetFriendsVariable(s32, s32, s32, bool, s32, u32, NpTus::OrbisNpTusVariable*, NpTus::OrbisNpTusVariableA*, u64, std::shared_ptr<NpTus::TusRequestCtx>, u32, u32*, NpTus::OrbisNpTusVariableForCrossSave*) { return OFFLINE; }
s32 NpHandler::TusGetMultiSlotDataStatus(s32, s32, const std::string&, const std::string&, s64, const std::vector<s32>&, NpTus::OrbisNpTusDataStatus*, NpTus::OrbisNpTusDataStatusA*, u64, std::shared_ptr<NpTus::TusRequestCtx>, NpTus::OrbisNpTusDataStatusForCrossSave*) { return OFFLINE; }
s32 NpHandler::TusSetData(s32, s32, const std::string&, const std::string&, s64, s32, const std::vector<u8>&, const std::vector<u8>&, bool, s64, const std::string&, bool, u64, std::shared_ptr<NpTus::TusRequestCtx>) { return OFFLINE; }

s32 NpHandler::RegisterStateCallback(StateCallback cb, void* userdata) {
    std::lock_guard lock(m_mutex_cbs);
    const s32 h = m_next_handle++;
    m_state_cbs.push_back({h, std::move(cb), userdata});
    return h;
}

void NpHandler::UnregisterStateCallback(s32 handle) {
    std::lock_guard lock(m_mutex_cbs);
    m_state_cbs.erase(std::remove_if(m_state_cbs.begin(), m_state_cbs.end(),
                                     [handle](const CbEntry& e) { return e.handle == handle; }),
                      m_state_cbs.end());
}

bool IsValidNpCommId(const std::string& id) {
    return !id.empty() && std::any_of(id.begin(), id.end(), [](char c) { return c != '\0'; });
}

}
