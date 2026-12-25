

#pragma once

#include <memory>

#include "common/dynamic_library.h"

namespace Core::Frontend {

class GraphicsContext {
public:
    virtual ~GraphicsContext() = default;

    virtual void SwapBuffers() {}

    virtual void MakeCurrent() {}

    virtual void DoneCurrent() {}

    virtual std::shared_ptr<Common::DynamicLibrary> GetDriverLibrary() {
        return {};
    }

    class Scoped {
    public:
        [[nodiscard]] explicit Scoped(GraphicsContext& context_) : context(context_) {
            context.MakeCurrent();
        }
        ~Scoped() {
            if (active) {
                context.DoneCurrent();
            }
        }

        void Cancel() {
            active = false;
        }

    private:
        GraphicsContext& context;
        bool active{true};
    };

    [[nodiscard]] Scoped Acquire() {
        return Scoped{*this};
    }
};

}
