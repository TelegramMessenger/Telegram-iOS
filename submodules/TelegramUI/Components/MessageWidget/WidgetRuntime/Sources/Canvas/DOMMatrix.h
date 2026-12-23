// geometry-1's DOMMatrix, its attributes only (V5d plan, Task 3): what getTransform() returns and setTransform(matrix)
// reads. No DOMMatrixReadOnly and no methods (IDL/README.md).
#pragma once

#include "Sources/Engine/Atom.h"
#include "Sources/Engine/Cx.h"
#include "Sources/Engine/String.h"
#include "Sources/Engine/Value.h"
#include "Sources/Support/PlatformObject.h"
#include <array>
#include <optional>

#include "Sources/Canvas/CanvasInterpreter.h"

namespace wr {

class DOMMatrix : public PlatformObject {
public:
    /// The identity, a sequence of 6 numbers (a 2D matrix) or 16 (column-major m11 … m44); any other length, or a
    /// non-sequence, is a TypeError.
    static Ref<DOMMatrix> construct(Cx* ctx, std::optional<Value> init);
    static Ref<DOMMatrix> fromMatrix(Cx* ctx, const canvas::Matrix& m);
    DOMMatrix() = default;

    Unrestricted a(Cx*) const { return {m[0]}; }
    Unrestricted b(Cx*) const { return {m[1]}; }
    Unrestricted c(Cx*) const { return {m[4]}; }
    Unrestricted d(Cx*) const { return {m[5]}; }
    Unrestricted e(Cx*) const { return {m[12]}; }
    Unrestricted f(Cx*) const { return {m[13]}; }
    void setA(Cx*, Unrestricted v) { m[0] = v.value; }
    void setB(Cx*, Unrestricted v) { m[1] = v.value; }
    void setC(Cx*, Unrestricted v) { m[4] = v.value; }
    void setD(Cx*, Unrestricted v) { m[5] = v.value; }
    void setE(Cx*, Unrestricted v) { m[12] = v.value; }
    void setF(Cx*, Unrestricted v) { m[13] = v.value; }

#define WR_DOMMATRIX_MEMBER(name, index, threeD)                                                                       \
    Unrestricted name(Cx*) const { return {m[index]}; }                                                         \
    void set_##name(double v) {                                                                                        \
        m[index] = v;                                                                                                  \
        if (threeD) {                                                                                                  \
            is2DFlag = is2DFlag && v == (index % 5 == 0 ? 1.0 : 0.0);                                                  \
        }                                                                                                              \
    }
    WR_DOMMATRIX_MEMBER(m11, 0, false)
    WR_DOMMATRIX_MEMBER(m12, 1, false)
    WR_DOMMATRIX_MEMBER(m13, 2, true)
    WR_DOMMATRIX_MEMBER(m14, 3, true)
    WR_DOMMATRIX_MEMBER(m21, 4, false)
    WR_DOMMATRIX_MEMBER(m22, 5, false)
    WR_DOMMATRIX_MEMBER(m23, 6, true)
    WR_DOMMATRIX_MEMBER(m24, 7, true)
    WR_DOMMATRIX_MEMBER(m31, 8, true)
    WR_DOMMATRIX_MEMBER(m32, 9, true)
    WR_DOMMATRIX_MEMBER(m33, 10, true)
    WR_DOMMATRIX_MEMBER(m34, 11, true)
    WR_DOMMATRIX_MEMBER(m41, 12, false)
    WR_DOMMATRIX_MEMBER(m42, 13, false)
    WR_DOMMATRIX_MEMBER(m43, 14, true)
    WR_DOMMATRIX_MEMBER(m44, 15, true)
#undef WR_DOMMATRIX_MEMBER
    void setM11(Cx*, Unrestricted v) { set_m11(v.value); }
    void setM12(Cx*, Unrestricted v) { set_m12(v.value); }
    void setM13(Cx*, Unrestricted v) { set_m13(v.value); }
    void setM14(Cx*, Unrestricted v) { set_m14(v.value); }
    void setM21(Cx*, Unrestricted v) { set_m21(v.value); }
    void setM22(Cx*, Unrestricted v) { set_m22(v.value); }
    void setM23(Cx*, Unrestricted v) { set_m23(v.value); }
    void setM24(Cx*, Unrestricted v) { set_m24(v.value); }
    void setM31(Cx*, Unrestricted v) { set_m31(v.value); }
    void setM32(Cx*, Unrestricted v) { set_m32(v.value); }
    void setM33(Cx*, Unrestricted v) { set_m33(v.value); }
    void setM34(Cx*, Unrestricted v) { set_m34(v.value); }
    void setM41(Cx*, Unrestricted v) { set_m41(v.value); }
    void setM42(Cx*, Unrestricted v) { set_m42(v.value); }
    void setM43(Cx*, Unrestricted v) { set_m43(v.value); }
    void setM44(Cx*, Unrestricted v) { set_m44(v.value); }

    bool is2D(Cx*) const { return is2DFlag; }
    bool isIdentity(Cx*) const;
    canvas::Matrix matrix2D() const { return canvas::Matrix{m[0], m[1], m[4], m[5], m[12], m[13]}; }

    /// Column-major, as geometry-1 numbers them: m11 m12 m13 m14 m21 … m44.
    std::array<double, 16> m{1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1};
    bool is2DFlag = true;
};

} // namespace wr
