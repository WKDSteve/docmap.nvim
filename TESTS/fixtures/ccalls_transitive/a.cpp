#include "b.hpp"

int run(int x) {
    return deep(x) + shared(x) + cfg::mutate(x);
}
