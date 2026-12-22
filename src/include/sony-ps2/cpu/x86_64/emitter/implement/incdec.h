
#pragma once


namespace x86Emitter
{

	struct xImpl_IncDec
	{
		bool isDec;

		void operator()(const xRegisterInt& to) const;
		void operator()(const xIndirect64orLess& to) const;
	};

}
