

#pragma once

#include <chrono>
#include <cstddef>
#include <optional>
#include <span>

#include "common/types.h"

#ifdef _WIN32
#include <winsock2.h>
#include <ws2tcpip.h>
#else
#include <arpa/inet.h>
#include <netinet/in.h>
#include <sys/socket.h>
#include <sys/types.h>
#endif

namespace Core::Net::Host {

#ifdef _WIN32
using NativeSocket = SOCKET;
inline constexpr NativeSocket InvalidSocket = INVALID_SOCKET;
#else
using NativeSocket = int;
inline constexpr NativeSocket InvalidSocket = -1;
#endif

using Clock = std::chrono::steady_clock;
using Deadline = std::optional<Clock::time_point>;

Deadline DeadlineFromSocketTimeout(std::chrono::microseconds timeout);

enum class Error : s32 {
    Ok = 0,
    Perm = 1,
    NoEnt = 2,
    Intr = 4,
    Io = 5,
    BadF = 9,
    NoMem = 12,
    Acces = 13,
    Fault = 14,
    NotBlk = 15,
    Busy = 16,
    Exist = 17,
    NoDev = 19,
    Inval = 22,
    NFile = 23,
    MFile = 24,
    NoSpc = 28,
    Pipe = 32,
    WouldBlock = 35,
    InProgress = 36,
    Already = 37,
    NotSock = 38,
    DestAddrReq = 39,
    MsgSize = 40,
    ProtoType = 41,
    NoProtoOpt = 42,
    ProtoNoSupport = 43,
    SocktNoSupport = 44,
    OpNotSupp = 45,
    PfNoSupport = 46,
    AfNoSupport = 47,
    AddrInUse = 48,
    AddrNotAvail = 49,
    NetDown = 50,
    NetUnreach = 51,
    NetReset = 52,
    ConnAborted = 53,
    ConnReset = 54,
    NoBufs = 55,
    IsConn = 56,
    NotConn = 57,
    TooManyRefs = 59,
    TimedOut = 60,
    ConnRefused = 61,
    Loop = 62,
    NameTooLong = 63,
    HostDown = 64,
    HostUnreach = 65,
    NotEmpty = 66,
    Canceled = 85,
    Internal = 204,
};

Error TranslateNative(int native_code);
Error LastError();

struct IoResult {
    s64 value;
    Error error;
};

bool Initialize();
void Shutdown();
NativeSocket CreateSocket(int family, int type, int protocol, Error* error);
bool ConfigureSocket(NativeSocket s, int type);
void CloseSocket(NativeSocket s);
Error CreateSocketPair(int family, int type, int protocol, NativeSocket out[2]);

Error PrepareBind(NativeSocket s, bool reuse_addr, bool reuse_port);
#ifdef __APPLE__
inline constexpr int LingerOption = SO_LINGER_SEC;
#else
inline constexpr int LingerOption = SO_LINGER;
#endif

void PrepareClose(NativeSocket s, bool guest_blocking);
Error Bind(NativeSocket s, const sockaddr* addr, socklen_t len);
Error Listen(NativeSocket s, int backlog);
Error ShutdownSocket(NativeSocket s, int how);
Error Connect(NativeSocket s, const sockaddr* addr, socklen_t len);
Error PendingSocketError(NativeSocket s);
IoResult BytesReadable(NativeSocket s);
NativeSocket Accept(NativeSocket s, sockaddr* addr, socklen_t* len, Error* error);
IoResult SendTo(NativeSocket s, const void* buf, size_t len, int flags, const sockaddr* addr,
                socklen_t addr_len);
IoResult RecvFrom(NativeSocket s, void* buf, size_t len, int flags, sockaddr* addr,
                  socklen_t* addr_len);

class WakeHandle {
public:
    WakeHandle();
    ~WakeHandle();
    WakeHandle(const WakeHandle&) = delete;
    WakeHandle& operator=(const WakeHandle&) = delete;

    bool Valid() const {
        return read_ != InvalidSocket;
    }
    void Signal() const;
    void Drain() const;
    NativeSocket PollHandle() const {
        return read_;
    }

private:
    void Reset();

    NativeSocket read_ = InvalidSocket;
    NativeSocket write_ = InvalidSocket;
};

enum Interest : u32 {
    Readable = 1u << 0,
    Writable = 1u << 1,
};

enum class WaitResult {
    Ready,
    TimedOut,
    Woken,
    Failed,
};

WaitResult WaitOne(NativeSocket s, u32 interest, const WakeHandle& wake, Deadline deadline);

enum EventBits : u32 {
    EvIn = 1u << 0,
    EvOut = 1u << 1,
    EvErr = 1u << 2,
    EvHup = 1u << 3,
    EvDescId = 1u << 4,
};

enum EpollFlags : u32 {
    OneShot = 1u << 0,
};

inline constexpr u64 ReservedTag = ~0ull;

struct EpollEvent {
    u64 tag;
    u32 events;
};

struct EpollWaitResult {
    s32 count;
    bool woken;
    Error error;
};

class HostEpoll {
public:
    HostEpoll();
    ~HostEpoll();
    HostEpoll(const HostEpoll&) = delete;
    HostEpoll& operator=(const HostEpoll&) = delete;

    bool Valid() const;

    Error Add(NativeSocket s, u64 tag, u32 events, u32 flags);
    Error Modify(NativeSocket s, u64 tag, u32 events, u32 flags);
    Error Remove(NativeSocket s);

    EpollWaitResult Wait(std::span<EpollEvent> out, Deadline deadline);
    void Wake();
    void DrainWake();

private:
#ifdef _WIN32
    void* handle_ = nullptr;
#else
    int handle_ = -1;
#endif
    WakeHandle wake_;
};

}
