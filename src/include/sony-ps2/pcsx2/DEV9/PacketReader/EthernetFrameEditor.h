
#pragma once

#include "DEV9/net.h"
#include "MAC_Address.h"
#include "Payload.h"

namespace PacketReader
{
	class EthernetFrameEditor
	{
	public:
		int headerLength = 14;
	private:
		NetPacket* basePkt;
		std::unique_ptr<PayloadPtrEditor> payload;

	public:
		EthernetFrameEditor(NetPacket* pkt);

		MAC_Address GetDestinationMAC() const;
		void SetDestinationMAC(MAC_Address value);
		MAC_Address GetSourceMAC() const;
		void SetSourceMAC(MAC_Address value);

		u16 GetProtocol() const;

		PayloadPtrEditor* GetPayload() const;
	};
}
