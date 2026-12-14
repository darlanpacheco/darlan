
#pragma once

#include <atomic>
#include <chrono>
#include <functional>
#include <map>
#include <memory>
#include <mutex>
#include <optional>
#include <string>
#include <thread>
#include <unordered_map>
#include <utility>
#include <vector>

#include "common/types.h"
#include "core/libraries/np/np_auth/np_auth_ctx.h"
#include "core/libraries/np/np_manager.h"
#include "core/libraries/np/np_matching2/np_matching2_cache.h"
#include "core/libraries/np/np_score/np_score.h"
#include "core/libraries/np/np_score/np_score_ctx.h"
#include "core/libraries/np/np_signaling/np_signaling_state.h"
#include "core/libraries/np/np_tus/np_tus.h"
#include "core/libraries/np/np_tus/np_tus_ctx.h"
#include "core/libraries/np/np_types.h"
#include "core/libraries/rtc/rtc.h"
#include "core/libraries/system/userservice.h"
#include "shadnet/client.h"

namespace Libraries::Np {

namespace NpMatching2 {
class ContextManager;
struct NpMatching2State;
}

bool IsValidNpCommId(const std::string& id);

class NpHandler {
public:
    class Matching2CacheGuard {
    public:
        Matching2CacheGuard(Matching2CacheGuard&&) noexcept = default;
        Matching2CacheGuard& operator=(Matching2CacheGuard&&) noexcept = default;
        Matching2CacheGuard(const Matching2CacheGuard&) = delete;
        Matching2CacheGuard& operator=(const Matching2CacheGuard&) = delete;

        NpMatching2::Matching2ContextCache* operator->() {
            return m_cache.get();
        }

        const NpMatching2::Matching2ContextCache* operator->() const {
            return m_cache.get();
        }

        NpMatching2::Matching2ContextCache& operator*() {
            return *m_cache;
        }

    private:
        friend class NpHandler;

        explicit Matching2CacheGuard(std::shared_ptr<NpMatching2::Matching2ContextCache> cache)
            : m_cache(std::move(cache)), m_lock(m_cache->mutex) {}

        std::shared_ptr<NpMatching2::Matching2ContextCache> m_cache;
        std::unique_lock<std::recursive_mutex> m_lock;
    };

    static NpHandler& GetInstance();

    NpHandler(const NpHandler&) = delete;
    NpHandler& operator=(const NpHandler&) = delete;

    void Initialize();

    void Shutdown();

    void OnUserLoggedIn(s32 user_id);
    void OnUserLoggedOut(s32 user_id);

    bool IsPsnSignedIn(s32 user_id) const;

    bool IsAnySignedIn() const;

    void SetAppearOffline(bool enable);
    bool IsAppearOffline() const {
        return m_appear_offline.load();
    }

    OrbisNpId GetNpId(s32 user_id) const;

    OrbisNpOnlineId GetOnlineId(s32 user_id) const;

    std::string GetAvatarUrl(s32 user_id) const;

    struct ProfileCard {
        bool ok = false;
        std::string online_id;
        std::string account_id;
        std::string relation;
        bool custom_picture = false;
        std::vector<u8> avatar_png;
    };

    ProfileCard FetchProfileCard(s32 user_id, const std::string& target) const;
    bool SendGriefReport(s32 user_id, const std::string& account_id,
                         const std::vector<std::string>& items) const;

    OrbisNpAccountId GetAccountId(s32 user_id) const;

    std::string GetBearerToken(s32 user_id) const;

    s32 RequestAuthorizationCode(s32 user_id, const std::string& client_id,
                                 const std::string& scope,
                                 std::shared_ptr<NpAuth::AuthRequestCtx> ctx);

    bool SendSessionInvitation(s32 user_id, const std::string& session_id,
                               const std::vector<std::string>& to, const std::string& message);

    void PostSessionInvitationEvent(s32 user_id, const std::string& session_id,
                                    const std::string& invitation_id,
                                    const std::string& accepter_online_id,
                                    const std::string& inviter_online_id,
                                    OrbisNpAccountId inviter_account_id);

    struct PendingInvitation {
        std::string session_id;
        std::string invitation_id;
        std::string from_npid;
        std::string to_npid;
        int64_t valid_until = 0;
        OrbisNpAccountId from_account_id = 0;
    };
    std::vector<PendingInvitation> GetPendingInvitations(s32 user_id) const;
    bool AcceptSessionInvitation(s32 user_id, const std::string& invitation_id);
    void DeclineSessionInvitation(s32 user_id, const std::string& invitation_id);

    struct GameCustomDataToSend {
        std::vector<std::string> to;
        std::string message;
        std::string data_name;
        std::string data_description;
        std::vector<std::pair<std::string, std::string>> localized_names;
        std::vector<std::pair<std::string, std::string>> localized_descriptions;
        s32 expire_minutes = 0;
        std::vector<std::string> platforms;
        bool is_url = false;
        std::string url;
        bool with_item_id = false;
        std::vector<u8> game_data;
        std::vector<u8> thumbnail;
    };
    struct GameCustomDataResult {
        bool ok = false;
        int http_status = 0;
        s64 error_code = 0;
        std::string message;
    };
    GameCustomDataResult SendGameCustomData(s32 user_id, const GameCustomDataToSend& item);

    struct ReceivedGameCustomData {
        s64 item_id = 0;
        std::string from_online_id;
        OrbisNpAccountId from_account_id = 0;
        std::string received_date;
        std::string expired_date;
        bool used = false;
        bool is_url = false;
        std::string url;
        std::string message;
        std::string data_name;
        std::string data_description;
        std::vector<std::string> platforms;
        std::vector<u8> thumbnail;
    };
    GameCustomDataResult ListReceivedGameCustomData(s32 user_id, const std::string& np_language,
                                                    std::vector<ReceivedGameCustomData>& out);

    void PostGameCustomDataEvent(s32 user_id, s64 item_id);

    u32 GetLocalIpAddr(s32 user_id) const;

    s32 GetUserIdByAccountId(u64 account_id) const;

    s32 GetUserIdByOnlineId(const OrbisNpOnlineId& online_id) const;

    void ResolveOnlineId(
        s32 user_id, const std::string& online_id,
        std::function<void(s32 result, u64 account_id, const std::string& canonical_online_id)>
            on_result);

    u32 GetNumFriends(s32 user_id) const;
    std::optional<std::string> GetFriendNpid(s32 user_id, u32 index) const;

    struct FriendInfo {
        std::string npid;
        bool online = false;
    };
    struct FriendListSnapshot {
        std::vector<FriendInfo> friends;
        std::vector<std::string> requests_received;
        std::vector<std::string> requests_sent;
        std::vector<std::string> blocked;
    };

    std::vector<s32> GetConnectedUsers() const;

    FriendListSnapshot GetFriendList(s32 user_id) const;

    s32 SendFriendRequest(s32 user_id, const std::string& npid);
    s32 RemoveFriend(s32 user_id, const std::string& npid);
    s32 BlockUser(s32 user_id, const std::string& npid);
    s32 UnblockUser(s32 user_id, const std::string& npid);

    void ReportTrophyUnlock(s32 user_id, s32 service_label, s32 trophy_id, u64 timestamp);
    void SyncTrophies(s32 user_id, s32 service_label,
                      const std::vector<std::pair<s32, u64>>& local_trophies,
                      std::function<void(const std::vector<std::pair<s32, u64>>&)> on_merged);

    s32 RecordScore(s32 user_id, s32 service_label, u32 boardId, s32 pcId, s64 score,
                    const char* comment, size_t commentLen, const u8* gameInfoData,
                    size_t gameInfoSize, u64 compareDate,
                    std::shared_ptr<NpScore::ScoreRequestCtx> req);

    s32 RecordGameData(s32 user_id, s32 service_label, u32 boardId, s32 pcId, s64 score,
                       const u8* data, size_t size, std::shared_ptr<NpScore::ScoreRequestCtx> req);

    s32 GetGameData(s32 user_id, s32 service_label, u32 boardId, const std::string& npId, s32 pcId,
                    void* dataOut, u64 recvSize, u64* totalSizeOut,
                    std::shared_ptr<NpScore::ScoreRequestCtx> req);

    s32 GetGameDataByAccountId(s32 user_id, s32 service_label, u32 boardId, u64 accountId, s32 pcId,
                               void* dataOut, u64 recvSize, u64* totalSizeOut,
                               std::shared_ptr<NpScore::ScoreRequestCtx> req);

    s32 GetBoardInfo(s32 user_id, s32 service_label, u32 boardId,
                     NpScore::OrbisNpScoreBoardInfo* boardInfo,
                     std::shared_ptr<NpScore::ScoreRequestCtx> req);

    s32 GetRankingByNpId(s32 user_id, s32 service_label, u32 boardId,
                         const std::vector<std::string>& npIds, const std::vector<s32>& pcIds,
                         NpScore::OrbisNpScorePlayerRankData* rankArray,
                         NpScore::OrbisNpScoreComment* commentArray,
                         NpScore::OrbisNpScoreGameInfo* infoArray,
                         Libraries::Rtc::OrbisRtcTick* lastSortDate, u32* totalRecord,
                         std::shared_ptr<NpScore::ScoreRequestCtx> req);

    s32 GetRankingByRange(s32 user_id, s32 service_label, u32 boardId, u32 startSerialRank,
                          u32 arrayNum, NpScore::OrbisNpScoreRankData* rankArray,
                          NpScore::OrbisNpScoreComment* commentArray,
                          NpScore::OrbisNpScoreGameInfo* infoArray,
                          Libraries::Rtc::OrbisRtcTick* lastSortDate, u32* totalRecord,
                          std::shared_ptr<NpScore::ScoreRequestCtx> req);

    s32 GetRankingByRangeA(s32 user_id, s32 service_label, u32 boardId, u32 startSerialRank,
                           u32 arrayNum, NpScore::OrbisNpScoreRankDataA* rankArray,
                           NpScore::OrbisNpScoreComment* commentArray,
                           NpScore::OrbisNpScoreGameInfo* infoArray,
                           Libraries::Rtc::OrbisRtcTick* lastSortDate, u32* totalRecord,
                           std::shared_ptr<NpScore::ScoreRequestCtx> req);

    s32 GetRankingByAccountId(s32 user_id, s32 service_label, u32 boardId,
                              const std::vector<u64>& accountIds, const std::vector<s32>& pcIds,
                              NpScore::OrbisNpScorePlayerRankDataA* rankArray,
                              NpScore::OrbisNpScoreComment* commentArray,
                              NpScore::OrbisNpScoreGameInfo* infoArray,
                              Libraries::Rtc::OrbisRtcTick* lastSortDate, u32* totalRecord,
                              std::shared_ptr<NpScore::ScoreRequestCtx> req);

    s32 GetFriendsRanking(s32 user_id, s32 service_label, u32 boardId, bool includeSelf,
                          u32 startSerialRank, u32 arrayNum,
                          NpScore::OrbisNpScoreRankData* rankArray,
                          NpScore::OrbisNpScoreComment* commentArray,
                          NpScore::OrbisNpScoreGameInfo* infoArray,
                          Libraries::Rtc::OrbisRtcTick* lastSortDate, u32* totalRecord,
                          std::shared_ptr<NpScore::ScoreRequestCtx> req);

    s32 GetFriendsRankingA(s32 user_id, s32 service_label, u32 boardId, bool includeSelf,
                           u32 startSerialRank, u32 arrayNum,
                           NpScore::OrbisNpScoreRankDataA* rankArray,
                           NpScore::OrbisNpScoreComment* commentArray,
                           NpScore::OrbisNpScoreGameInfo* infoArray,
                           Libraries::Rtc::OrbisRtcTick* lastSortDate, u32* totalRecord,
                           std::shared_ptr<NpScore::ScoreRequestCtx> req);

    s32 TusGetMultiSlotVariable(s32 user_id, s32 service_label, const std::string& ownerNpId,
                                const std::string& virtualUser, const std::vector<s32>& slotIds,
                                NpTus::OrbisNpTusVariable* variablesOut, u64 arrayNum,
                                std::shared_ptr<NpTus::TusRequestCtx> ctx,
                                NpTus::OrbisNpTusVariableA* variablesAOut = nullptr,
                                s64 ownerAccountId = 0,
                                NpTus::OrbisNpTusVariableForCrossSave* variablesCSOut = nullptr);
    s32 TusSetMultiSlotVariable(s32 user_id, s32 service_label, const std::string& ownerNpId,
                                const std::string& virtualUser, const std::vector<s32>& slotIds,
                                const std::vector<s64>& values,
                                std::shared_ptr<NpTus::TusRequestCtx> ctx, s64 ownerAccountId = 0);
    s32 TssGetData(s32 user_id, s32 service_label, s32 slotId, bool hasOffset, u64 offset,
                   bool hasLastByte, u64 lastByte, bool hasIfParam, s32 ifType, u64 ifLastModified,
                   NpTus::OrbisNpTssDataStatus* statusOut, void* dataOut, u64 dataCap,
                   std::shared_ptr<NpTus::TusRequestCtx> ctx, u64* contentLengthOut = nullptr);
    s32 TusGetData(s32 user_id, s32 service_label, const std::string& ownerNpId,
                   const std::string& virtualUser, s64 ownerAccountId, s32 slotId,
                   NpTus::OrbisNpTusDataStatusA* statusAOut, u64 statusCap, void* dataOut,
                   u64 dataCap, u64 dataOffset, std::shared_ptr<NpTus::TusRequestCtx> ctx,
                   NpTus::OrbisNpTusDataStatus* statusOut = nullptr,
                   NpTus::OrbisNpTusDataStatusForCrossSave* statusCSOut = nullptr);
    s32 TusDeleteMultiSlotData(s32 user_id, s32 service_label, const std::string& ownerNpId,
                               const std::string& virtualUser, s64 ownerAccountId,
                               const std::vector<s32>& slotIds,
                               std::shared_ptr<NpTus::TusRequestCtx> ctx);
    s32 TusDeleteMultiSlotVariable(s32 user_id, s32 service_label, const std::string& ownerNpId,
                                   const std::string& virtualUser, s64 ownerAccountId,
                                   const std::vector<s32>& slotIds,
                                   std::shared_ptr<NpTus::TusRequestCtx> ctx);
    s32 TusGetMultiUserDataStatus(s32 user_id, s32 service_label, s32 slotId,
                                  const std::vector<std::string>& ownerNpIds,
                                  const std::vector<std::string>& virtualUsers,
                                  const std::vector<s64>& ownerAccountIds,
                                  NpTus::OrbisNpTusDataStatus* statusOut,
                                  NpTus::OrbisNpTusDataStatusA* statusAOut, u64 arrayNum,
                                  std::shared_ptr<NpTus::TusRequestCtx> ctx,
                                  NpTus::OrbisNpTusDataStatusForCrossSave* statusCSOut = nullptr);
    s32 TusGetMultiUserVariable(s32 user_id, s32 service_label, s32 slotId,
                                const std::vector<std::string>& ownerNpIds,
                                const std::vector<std::string>& virtualUsers,
                                const std::vector<s64>& ownerAccountIds,
                                NpTus::OrbisNpTusVariable* variablesOut,
                                NpTus::OrbisNpTusVariableA* variablesAOut, u64 arrayNum,
                                std::shared_ptr<NpTus::TusRequestCtx> ctx,
                                NpTus::OrbisNpTusVariableForCrossSave* variablesCSOut = nullptr);
    s32 TusTryAndSetVariable(s32 user_id, s32 service_label, const std::string& ownerNpId,
                             const std::string& virtualUser, s64 ownerAccountId, s32 slotId,
                             s32 opeType, s64 value, bool hasCompare, s64 compareValue,
                             bool hasAuthorCheck, s64 isLastChangedAuthor,
                             const std::string& isLastChangedAuthorNpId, bool hasDateCheck,
                             u64 isLastChangedDate, NpTus::OrbisNpTusVariable* variableOut,
                             NpTus::OrbisNpTusVariableA* variableAOut,
                             std::shared_ptr<NpTus::TusRequestCtx> ctx,
                             NpTus::OrbisNpTusVariableForCrossSave* variableCSOut = nullptr);
    s32 TusAddAndGetVariable(s32 user_id, s32 service_label, const std::string& ownerNpId,
                             const std::string& virtualUser, s64 ownerAccountId, s32 slotId,
                             s64 inVariable, bool hasAuthorCheck, s64 isLastChangedAuthor,
                             const std::string& isLastChangedAuthorNpId, bool hasDateCheck,
                             u64 isLastChangedDate, NpTus::OrbisNpTusVariable* variableOut,
                             NpTus::OrbisNpTusVariableA* variableAOut,
                             std::shared_ptr<NpTus::TusRequestCtx> ctx,
                             NpTus::OrbisNpTusVariableForCrossSave* variableCSOut = nullptr);
    s32 TusGetFriendsDataStatus(s32 user_id, s32 service_label, s32 slotId, bool includeSelf,
                                s32 sortType, u32 max, NpTus::OrbisNpTusDataStatus* statusOut,
                                NpTus::OrbisNpTusDataStatusA* statusAOut, u64 arrayNum,
                                std::shared_ptr<NpTus::TusRequestCtx> ctx, u32 startOffset = 0,
                                u32* hitsOut = nullptr,
                                NpTus::OrbisNpTusDataStatusForCrossSave* statusCSOut = nullptr);
    s32 TusGetFriendsVariable(s32 user_id, s32 service_label, s32 slotId, bool includeSelf,
                              s32 sortType, u32 max, NpTus::OrbisNpTusVariable* variablesOut,
                              NpTus::OrbisNpTusVariableA* variablesAOut, u64 arrayNum,
                              std::shared_ptr<NpTus::TusRequestCtx> ctx, u32 startOffset = 0,
                              u32* hitsOut = nullptr,
                              NpTus::OrbisNpTusVariableForCrossSave* variablesCSOut = nullptr);
    s32 TusGetMultiSlotDataStatus(s32 user_id, s32 service_label, const std::string& ownerNpId,
                                  const std::string& virtualUser, s64 ownerAccountId,
                                  const std::vector<s32>& slotIds,
                                  NpTus::OrbisNpTusDataStatus* statusOut,
                                  NpTus::OrbisNpTusDataStatusA* statusAOut, u64 arrayNum,
                                  std::shared_ptr<NpTus::TusRequestCtx> ctx,
                                  NpTus::OrbisNpTusDataStatusForCrossSave* statusCSOut = nullptr);
    s32 TusSetData(s32 user_id, s32 service_label, const std::string& ownerNpId,
                   const std::string& virtualUser, s64 ownerAccountId, s32 slotId,
                   const std::vector<u8>& blob, const std::vector<u8>& info, bool hasAuthorCheck,
                   s64 isLastChangedAuthor, const std::string& isLastChangedAuthorNpId,
                   bool hasDateCheck, u64 isLastChangedDate,
                   std::shared_ptr<NpTus::TusRequestCtx> ctx);
    using StateCallback = std::function<void(Libraries::UserService::OrbisUserServiceUserId user_id,
                                             NpManager::OrbisNpState state)>;

    s32 RegisterStateCallback(StateCallback cb, void* userdata);
    void UnregisterStateCallback(s32 handle);

    Matching2CacheGuard LockMatching2Cache(NpMatching2::OrbisNpMatching2ContextId ctx_id);
    void ResetMatching2Cache(NpMatching2::OrbisNpMatching2ContextId ctx_id);
    void ResetMatching2Caches();
    NpMatching2::ContextManager& GetMatching2ContextManager();
    NpMatching2::NpMatching2State& GetMatching2State();

    NpSignaling::NpSignalingState& GetSignalingState() {
        return m_signaling_state;
    }

    const NpSignaling::NpSignalingState& GetSignalingState() const {
        return m_signaling_state;
    }

private:
    NpHandler();
    ~NpHandler();

    bool ConnectUser(s32 user_id, const std::string& host, u16 port, const std::string& npid,
                     const std::string& password, const std::string& token);

    bool ConnectUserById(s32 user_id);

    std::pair<std::string, u16> ParseServerAddress() const;

    void StartWorker();

    void DisconnectUser(s32 user_id);
    void FailPendingRequests(s32 user_id, s32 error_code);

    void WorkerThread();
    void MarkForReconnect(s32 user_id);
    void TryReconnect();
    void FireStateCallback(s32 user_id, NpManager::OrbisNpState state);

    void OnFriendQuery(s32 user_id, const ShadNet::NotifyFriendQuery& n);
    void OnFriendNew(s32 user_id, const ShadNet::NotifyFriendNew& n);
    void OnFriendLost(s32 user_id, const ShadNet::NotifyFriendLost& n);
    void OnFriendStatus(s32 user_id, const ShadNet::NotifyFriendStatus& n);
    void OnWebApiPushEvent(s32 user_id, const ShadNet::NotifyWebApiPushEvent& n);
    void OnServiceUnavailable(s32 user_id, const ShadNet::NotifyServiceUnavailable& n);
    void OnClientRejected(s32 user_id, const ShadNet::NotifyClientRejected& n);
    void OnLoginResult(s32 user_id, const ShadNet::LoginResult& res);

    void OnAsyncReply(s32 user_id, ShadNet::CommandType cmd, u64 pkt_id, ShadNet::ErrorType error,
                      const std::vector<u8>& body);

    void OnScoreReply(s32 user_id, ShadNet::CommandType cmd, u64 pkt_id, ShadNet::ErrorType error,
                      const std::vector<u8>& body);

    void OnTusReply(s32 user_id, ShadNet::CommandType cmd, u64 pkt_id, ShadNet::ErrorType error,
                    const std::vector<u8>& body);

    std::string GetNpCommId(s32 service_label) const;

    std::atomic<bool> m_appear_offline{false};

    mutable std::mutex m_mutex_clients;
    std::map<s32, std::shared_ptr<ShadNet::ShadNetClient>> m_clients;
    std::map<s32, OrbisNpId> m_np_ids;

    struct PendingScoreRequest {
        std::shared_ptr<NpScore::ScoreRequestCtx> req;
        ShadNet::CommandType cmd;
        s32 user_id = -1;
        std::vector<std::string> requestedNpIds;
        NpScore::OrbisNpScorePlayerRankData* rankArray = nullptr;
        NpScore::OrbisNpScoreRankData* plainRankArray = nullptr;
        NpScore::OrbisNpScoreRankDataA* aRankArray = nullptr;
        NpScore::OrbisNpScorePlayerRankDataA* aPlayerRankArray = nullptr;
        NpScore::OrbisNpScoreComment* commentArray = nullptr;
        NpScore::OrbisNpScoreGameInfo* infoArray = nullptr;
        NpScore::OrbisNpScoreBoardInfo* boardInfo = nullptr;
        void* dataOut = nullptr;
        u64 recvSize = 0;
        u64* totalSizeOut = nullptr;
        Libraries::Rtc::OrbisRtcTick* lastSortDate = nullptr;
        u32* totalRecord = nullptr;
        u64 arrayNum = 0;
    };
    mutable std::mutex m_mutex_pending_score;
    std::map<u64, PendingScoreRequest> m_pending_score;

    std::mutex m_mutex_pending_trophy;
    std::map<u64, std::function<void(const std::vector<std::pair<s32, u64>>&)>> m_pending_trophy;
    void OnTrophyReply(s32 user_id, ShadNet::CommandType cmd, u64 pkt_id, ShadNet::ErrorType error,
                       const std::vector<u8>& body);

    struct PendingLookupRequest {
        s32 user_id = -1;
        std::function<void(s32 result, u64 account_id, const std::string& canonical_online_id)>
            on_result;
    };
    mutable std::mutex m_mutex_pending_lookup;
    std::map<u64, PendingLookupRequest> m_pending_lookup;
    void OnLookupReply(s32 user_id, ShadNet::CommandType cmd, u64 pkt_id, ShadNet::ErrorType error,
                       const std::vector<u8>& body);

    struct PendingTusRequest {
        std::shared_ptr<NpTus::TusRequestCtx> req;
        ShadNet::CommandType cmd;
        s32 user_id = -1;
        NpTus::OrbisNpTusVariable* variableArray = nullptr;
        NpTus::OrbisNpTusVariableA* variableArrayA = nullptr;
        NpTus::OrbisNpTusVariableForCrossSave* variableArrayCS = nullptr;
        NpTus::OrbisNpTusDataStatus* statusArray = nullptr;
        NpTus::OrbisNpTusDataStatusA* statusArrayA = nullptr;
        NpTus::OrbisNpTusDataStatusForCrossSave* statusArrayCS = nullptr;
        void* dataOut = nullptr;
        u64 dataCap = 0;
        u64 dataOffset = 0;
        u64 statusCap = 0;
        NpTus::OrbisNpTssDataStatus* tssStatusOut = nullptr;
        u64* tssContentLengthOut = nullptr;
        u32* totalOut = nullptr;
        u64 arrayNum = 0;
    };
    mutable std::mutex m_mutex_pending_tus;
    std::map<u64, PendingTusRequest> m_pending_tus;

    struct PendingAuthRequest {
        std::shared_ptr<NpAuth::AuthRequestCtx> req;
        s32 user_id = -1;
    };
    mutable std::mutex m_mutex_pending_auth;
    std::map<u64, PendingAuthRequest> m_pending_auth;
    void OnAuthReply(s32 user_id, ShadNet::CommandType cmd, u64 pkt_id, ShadNet::ErrorType error,
                     const std::vector<u8>& body);

    std::atomic<bool> m_initialized{false};
    std::atomic<bool> m_worker_running{false};
    std::thread m_worker_thread;

    struct ReconnectState {
        std::chrono::steady_clock::time_point next_attempt{};
        std::chrono::milliseconds backoff{0};
    };
    std::unordered_map<s32, ReconnectState> m_reconnect;

    mutable std::mutex m_mutex_pending_invites;
    std::unordered_map<s32, std::vector<PendingInvitation>> m_pending_invites;

    struct CbEntry {
        s32 handle;
        StateCallback cb;
        void* userdata;
    };
    mutable std::mutex m_mutex_cbs;
    std::vector<CbEntry> m_state_cbs;
    s32 m_next_handle{1};

    mutable std::mutex m_mutex_friend_state;
    std::map<s32, FriendListSnapshot> m_friend_state;

    mutable std::mutex m_mutex_matching2_cache;
    std::map<NpMatching2::OrbisNpMatching2ContextId,
             std::shared_ptr<NpMatching2::Matching2ContextCache>>
        m_matching2_cache;
    std::unique_ptr<NpMatching2::ContextManager> m_matching2_contexts;
    std::unique_ptr<NpMatching2::NpMatching2State> m_matching2_state;
    NpSignaling::NpSignalingState m_signaling_state;
};

}
