// One widget's engine context: what the runtime calls its engine through. The value API grows here.
#pragma once

#include "Sources/Engine/Engine.h"

namespace wr {

/// One per Runtime, made by its backend and owned by the Runtime.
class Cx {
public:
    virtual ~Cx() = default;
    Cx(const Cx&) = delete;
    Cx& operator=(const Cx&) = delete;

    virtual EngineKind kind() const = 0;
    Runtime& runtime() const { return *m_runtime; }

protected:
    explicit Cx(Runtime& runtime) : m_runtime(&runtime) {}

private:
    Runtime* m_runtime;
};

} // namespace wr
