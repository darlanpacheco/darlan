
#pragma once

#include "DEV9/Sessions/BaseSession.h"

namespace Sessions
{
	class UDP_BaseSession : public BaseSession
	{
	public:
		UDP_BaseSession(ConnectionKey parKey, PacketReader::IP::IP_Address parAdapterIP)
			: BaseSession(parKey, parAdapterIP)
		{
		}

		virtual bool WillRecive(PacketReader::IP::IP_Address parDestIP) = 0;
		virtual void ForceClose() { RaiseEventConnectionClosed(); };
	};
}
