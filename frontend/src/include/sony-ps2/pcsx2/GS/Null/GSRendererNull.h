
#pragma once

#include "GS/Common/GSRenderer.h"

class GSRendererNull final : public GSRenderer
{
public:
	GSRendererNull();

protected:
	void VSync(u32 field, bool registers_written, bool idle_frame) override;
	void Draw() override;
	GSTexture* GetOutput(int i, float& scale, int& y_offset) override;
};
