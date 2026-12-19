#include "c.hpp"

int deep(int x) { return x + 1; }
int shared(int x) { return x; }
namespace cfg {
int mutate(int x) { return x * 2; }
}
