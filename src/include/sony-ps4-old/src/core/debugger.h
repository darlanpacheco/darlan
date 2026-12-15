
#pragma once

namespace Core::Debugger {

bool IsDebuggerAttached();

void WaitForDebuggerAttach();

int GetCurrentPid();

void WaitForPid(int pid);

}