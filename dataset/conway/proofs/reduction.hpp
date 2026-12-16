#pragma once

#include <cassert>
#include <cstddef>

#ifdef NDEBUG
#error Assertions must be enabled for the proof harness
#endif

namespace conway_proof {
#include "domains.inc"

template<std::size_t Rows, class Model, class Input>
void check_cpp_law(const Model &model, const Input &x)
{
    static_assert(Rows > 0);
    const std::size_t i = model.index(x);
    assert(i < Rows);
    const auto representative = model.input(i);
    const auto reduced = model.observe(representative);
    const auto actual = model.observe(x);
    assert(actual == model.restore(x, reduced));
}
}
