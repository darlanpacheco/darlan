
#include "DEV9/PacketReader/EthernetFrame.h"
#include "DEV9/PacketReader/NetLib.h"

namespace PacketReader
{
	EthernetFrame::EthernetFrame(Payload* data)
		: payload{data}
	{
	}
	EthernetFrame::EthernetFrame(NetPacket* pkt)
	{
		int offset = 0;
		NetLib::ReadMACAddress((u8*)pkt->buffer, &offset, &destinationMAC);
		NetLib::ReadMACAddress((u8*)pkt->buffer, &offset, &sourceMAC);

		headerLength = 14;


		NetLib::ReadUInt16((u8*)pkt->buffer, &offset, &protocol);


		payload = std::make_unique<PayloadPtr>((u8*)&pkt->buffer[offset], pkt->size - headerLength);
	}

	Payload* EthernetFrame::GetPayload()
	{
		return payload.get();
	}

	void EthernetFrame::WritePacket(NetPacket* pkt)
	{
		int counter = 0;

		pkt->size = headerLength + payload->GetLength();
		NetLib::WriteMACAddress((u8*)pkt->buffer, &counter, destinationMAC);
		NetLib::WriteMACAddress((u8*)pkt->buffer, &counter, sourceMAC);
		NetLib::WriteUInt16((u8*)pkt->buffer, &counter, protocol);
		payload->WriteBytes((u8*)pkt->buffer, &counter);
	}
}
