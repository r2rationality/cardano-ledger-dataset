#include <cassert>
#include <cstdint>

#ifdef NDEBUG
#error Assertions must be enabled for the proof harness
#endif

using slot = std::uint64_t;

extern "C" slot nondet_slot();
extern "C" bool nondet_flag();
extern bool implementation_in_interval(slot now, bool has_lower, slot lower, bool has_upper, slot upper);

static unsigned rank_of(slot value, slot now, bool has_lower, slot lower, bool has_upper, slot upper)
{
    return unsigned(now < value) + unsigned(has_lower && lower < value)
         + unsigned(has_upper && upper < value);
}

int main()
{
    constexpr bool accepted[] = {
#include "interval.inc"
    };
    static_assert(sizeof(accepted) / sizeof(bool) == 48, "incomplete oracle table");

    const auto now = nondet_slot();
    const auto lower = nondet_slot();
    const auto upper = nondet_slot();
    const auto has_lower = nondet_flag();
    const auto has_upper = nondet_flag();
    const auto s = rank_of(now, now, has_lower, lower, has_upper, upper);
    const auto l = rank_of(lower, now, has_lower, lower, has_upper, upper);
    const auto u = rank_of(upper, now, has_lower, lower, has_upper, upper);
    const auto i = 16 * s + 4 * (has_lower ? 1 + l : 0) + (has_upper ? 1 + u : 0);
    assert(i < 48);
    const auto expected = (!has_lower || lower <= now) && (!has_upper || now < upper);
    assert(accepted[i] == expected);
    assert(implementation_in_interval(now, has_lower, lower, has_upper, upper) == accepted[i]);
}
