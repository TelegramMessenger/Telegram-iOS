// The bindings generator's fixture through its generated C API (`Bindings/tests/Fixture.lean`): an `Int` keeps its
// sign (and wraps outside `Int64`), an `Option` crosses both ways, a type Swift both builds and reads round-trips, and
// so do a structure of one field (`Wrapped`) and a type applied to the spec's argument (`Carrier Nat`). Every function
// consumes its object arguments, so an object read twice is incremented before each read.

#include <stdint.h>
#include <stdio.h>
#include <string.h>

#include <lean/lean.h>

#include "BindingsFixtureBindings.h"

extern void lean_initialize_runtime_module(void);
extern lean_object *initialize_BindingsFixtureExport(uint8_t builtin);

#define CHECK(condition) do { \
    if (!(condition)) { \
        fprintf(stderr, "%s:%d: CHECK failed: %s\n", __FILE__, __LINE__, #condition); \
        return 1; \
    } \
} while (0)

/// `Wrapped` has one field: built, read, and passed to and from functions as any structure.
static int test_wrapped(void) {
    CHECK(bindings_fixture_fn_unwrap(bindings_fixture_mk_Wrapped_mk(41)) == 41);
    CHECK(bindings_fixture_fn_unwrap(bindings_fixture_fn_wrapNext(bindings_fixture_mk_Wrapped_mk(41))) == 42);
    void *wrapped = bindings_fixture_mk_Wrapped_mk(9);
    lean_inc((lean_object *)wrapped);
    CHECK(bindings_fixture_tag_Wrapped(wrapped) == 0);
    CHECK(bindings_fixture_get_Wrapped_mk_n(wrapped) == 9);
    return 0;
}

/// `Carrier Nat` through `echoCarrier`: every constructor comes back with its tag and fields.
static int test_carrier_round_trip(void) {
    void *one = bindings_fixture_fn_echoCarrier(bindings_fixture_mk_Carrier_one(7, bindings_fixture_mk_Wrapped_mk(3)));
    lean_inc((lean_object *)one);
    CHECK(bindings_fixture_tag_Carrier(one) == 1);
    lean_inc((lean_object *)one);
    CHECK(bindings_fixture_get_Carrier_one_a(one) == 7);
    void *w = bindings_fixture_get_Carrier_one_w(one);
    CHECK(bindings_fixture_get_Wrapped_mk_n(w) == 3);

    void *items = bindings_fixture_array_Nat_empty(2);
    items = bindings_fixture_array_Nat_push(items, 1);
    items = bindings_fixture_array_Nat_push(items, 2);
    void *many = bindings_fixture_fn_echoCarrier(bindings_fixture_mk_Carrier_many(items, bindings_fixture_option_Nat_some(5)));
    lean_inc((lean_object *)many);
    CHECK(bindings_fixture_tag_Carrier(many) == 2);
    lean_inc((lean_object *)many);
    void *readItems = bindings_fixture_get_Carrier_many_items(many);
    lean_inc((lean_object *)readItems);
    CHECK(bindings_fixture_array_Nat_size(readItems) == 2);
    lean_inc((lean_object *)readItems);
    CHECK(bindings_fixture_array_Nat_get(readItems, 0) == 1);
    CHECK(bindings_fixture_array_Nat_get(readItems, 1) == 2);
    void *o = bindings_fixture_get_Carrier_many_o(many);
    lean_inc((lean_object *)o);
    CHECK(bindings_fixture_option_Nat_is_some(o) == 1);
    CHECK(bindings_fixture_option_Nat_get(o) == 5);

    void *empty = bindings_fixture_fn_echoCarrier(bindings_fixture_mk_Carrier_empty());
    CHECK(bindings_fixture_tag_Carrier(empty) == 0);
    return 0;
}

int main(void) {
    lean_initialize_runtime_module();
    lean_object *res = initialize_BindingsFixtureExport(1);
    CHECK(lean_io_result_is_ok(res));
    lean_dec_ref(res);

    CHECK(bindings_fixture_fn_negate(-5) == 5);
    CHECK(bindings_fixture_fn_negate(0) == 0);
    CHECK(bindings_fixture_fn_negate(INT64_MIN + 1) == INT64_MAX);
    CHECK(bindings_fixture_fn_negate(INT64_MIN) == INT64_MIN);

    CHECK(bindings_fixture_fn_orZero(bindings_fixture_option_Nat_none()) == 0);
    CHECK(bindings_fixture_fn_orZero(bindings_fixture_option_Nat_some(7)) == 7);

    void *negative = bindings_fixture_fn_positive(-3);
    CHECK(bindings_fixture_option_Nat_is_some(negative) == 0);
    void *four = bindings_fixture_fn_positive(4);
    lean_inc((lean_object *)four);
    CHECK(bindings_fixture_option_Nat_is_some(four) == 1);
    CHECK(bindings_fixture_option_Nat_get(four) == 4);

    void *labels = bindings_fixture_array_Label_empty(2);
    labels = bindings_fixture_array_Label_push(labels, bindings_fixture_mk_Label_plain(1));
    labels = bindings_fixture_array_Label_push(labels,
        bindings_fixture_mk_Label_named(lean_mk_string("b"), bindings_fixture_option_Nat_none()));
    void *label = bindings_fixture_option_Label_some(
        bindings_fixture_mk_Label_named(lean_mk_string("a"), bindings_fixture_option_Nat_some(3)));
    void *box = bindings_fixture_fn_echo(bindings_fixture_mk_Box_mk(-42, label, labels));

    lean_inc((lean_object *)box);
    CHECK(bindings_fixture_get_Box_mk_value(box) == -42);

    lean_inc((lean_object *)box);
    void *readLabel = bindings_fixture_get_Box_mk_label(box);
    lean_inc((lean_object *)readLabel);
    CHECK(bindings_fixture_option_Label_is_some(readLabel) == 1);
    void *named = bindings_fixture_option_Label_get(readLabel);
    lean_inc((lean_object *)named);
    CHECK(bindings_fixture_tag_Label(named) == 1);
    lean_inc((lean_object *)named);
    void *text = bindings_fixture_get_Label_named_text(named);
    CHECK(strcmp(lean_string_cstr((lean_object *)text), "a") == 0);
    lean_dec((lean_object *)text);
    void *count = bindings_fixture_get_Label_named_count(named);
    lean_inc((lean_object *)count);
    CHECK(bindings_fixture_option_Nat_is_some(count) == 1);
    CHECK(bindings_fixture_option_Nat_get(count) == 3);

    void *readLabels = bindings_fixture_get_Box_mk_labels(box);
    lean_inc((lean_object *)readLabels);
    CHECK(bindings_fixture_array_Label_size(readLabels) == 2);
    lean_inc((lean_object *)readLabels);
    void *first = bindings_fixture_array_Label_get(readLabels, 0);
    lean_inc((lean_object *)first);
    CHECK(bindings_fixture_tag_Label(first) == 0);
    CHECK(bindings_fixture_get_Label_plain_n(first) == 1);
    void *second = bindings_fixture_array_Label_get(readLabels, 1);
    lean_inc((lean_object *)second);
    CHECK(bindings_fixture_tag_Label(second) == 1);
    lean_inc((lean_object *)second);
    void *secondText = bindings_fixture_get_Label_named_text(second);
    CHECK(strcmp(lean_string_cstr((lean_object *)secondText), "b") == 0);
    lean_dec((lean_object *)secondText);
    void *secondCount = bindings_fixture_get_Label_named_count(second);
    CHECK(bindings_fixture_option_Nat_is_some(secondCount) == 0);

    void *blank = bindings_fixture_mk_Label_blank();
    CHECK(bindings_fixture_tag_Label(blank) == 2);

    if (test_wrapped() != 0 || test_carrier_round_trip() != 0) {
        return 1;
    }

    puts("PASS");
    return 0;
}
