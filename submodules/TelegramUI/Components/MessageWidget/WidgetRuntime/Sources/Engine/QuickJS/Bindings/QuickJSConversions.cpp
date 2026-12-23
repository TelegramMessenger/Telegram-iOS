// The definitions of Sources/Engine/Convert.h: the converters of the glue the context runs, for the types hand-written
// members convert themselves. QuickJS's glue converts QuickJS's values; the value API's (the third build of the suite,
// and JSC) through Cx. Built into WidgetRuntime (the converters of dictionaries are generated).
#include "Sources/Engine/Convert.h"

#include "Generated/Bindings.h"
#include "Generated/QuickJSBindings.h"
#include "Generated/ValueAPIBindings.h"
#include "Sources/Engine/NeutralGlue.h"
#include "Sources/Engine/QuickJS/Glue.h"

namespace wr {

template <class T>
T convert(Cx* ctx, const Local& value, const ArgInfo& info) {
    if (ctx->glue() == Glue::ValueAPI) {
        return va::convert<T>(ctx, value, info);
    }
    return Converter<T>::from(ctx, qjs::raw(value), info);
}

template Unrestricted convert<Unrestricted>(Cx*, const Local&, const ArgInfo&);
template uint32_t convert<uint32_t>(Cx*, const Local&, const ArgInfo&);
template String convert<String>(Cx*, const Local&, const ArgInfo&);
template USVString convert<USVString>(Cx*, const Local&, const ArgInfo&);
template idl::DOMMatrix2DInit convert<idl::DOMMatrix2DInit>(Cx*, const Local&, const ArgInfo&);

} // namespace wr
