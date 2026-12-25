

#pragma once

#include <map>
#include <mutex>
#include <optional>

#include "core/net/p2p_crypto.h"
#include "core/net/p2p_transport.h"

namespace Core::Net::P2P {

namespace Wire {
constexpr u8 Marker = 0xFF;
constexpr u8 FlagValid = 0x80;
constexpr u8 FlagBroadcast = 0x40;
constexpr u8 FlagDigest = 0x20;
constexpr u8 KindDatagram = 3;
constexpr u8 KindStream = 7;
constexpr u16 SignalingVport = 0xFFFF;
}

using CommunicationId = std::array<u8, 4>;

struct KeyEntry {
    P2PKey key;
    u16 local_port = 0;
    u8 flags = 0;
    u8 id = 0;
};

class Keyring {
public:
    void AddPeerKey(const Endpoint& peer, const KeyEntry& entry);
    bool ReleasePeerKey(const Endpoint& peer, const P2PKey& key, u8 id);
    void RemoveKeysWithId(u8 id);
    void SetPeerKey(const Endpoint& peer, const P2PKey& key);
    void RemovePeerKey(const Endpoint& peer);
    void SetWildcardKey(std::optional<P2PKey> key);
    std::optional<P2PKey> GetWildcardKey() const;
    void SetDefaultKey(std::optional<P2PKey> key);
    std::optional<P2PKey> GetDefaultKey() const;
    std::optional<P2PKey> Find(const Endpoint& peer) const;
    std::optional<KeyEntry> FindPeerEntry(const Endpoint& peer) const;
    void SetCommunicationId(std::optional<CommunicationId> id);
    std::optional<CommunicationId> GetCommunicationId() const;

private:
    struct Installed {
        KeyEntry entry;
        int references = 1;
    };

    mutable std::mutex mutex;
    std::map<Endpoint, Installed> peer_keys;
    std::optional<P2PKey> wildcard_key;
    std::optional<P2PKey> default_key;
    std::optional<CommunicationId> communication_id;
};

class FramingCodec final : public Codec {
public:
    using BroadcastObserver = std::function<void(std::span<const u8>, const Endpoint&)>;
    static constexpr int MaxReportedBroadcasts = 16;

    explicit FramingCodec(std::shared_ptr<Keyring> keyring,
                          BroadcastObserver broadcast_observer = {});

    Decoded Decode(std::span<const u8> packet, const Endpoint& from) override;
    std::vector<u8> EncodeStream(std::span<const u8> tcp_segment, const Endpoint& to,
                                 Protection protection) override;
    std::vector<u8> EncodeDatagram(u16 src_vport, u16 dst_vport, std::span<const u8> payload,
                                   const Endpoint& to, Protection protection) override;
    std::vector<u8> EncodeSignaling(std::span<const u8> data, const Endpoint& to) override;
    PseudoHeader StreamPseudoHeader(const Endpoint& peer) override;

private:
    std::vector<u8> Protect(std::span<const u8> data, const Endpoint& to, Protection protection,
                            u8& mode) const;

    std::shared_ptr<Keyring> keyring;
    BroadcastObserver broadcast_observer;
    std::atomic<int> reported_broadcasts{0};
    std::mutex pseudo_mutex;
    std::map<Endpoint, PseudoHeader> pseudo_cache;
};

}
