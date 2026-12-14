#include <dlfcn.h>
#include <stdio.h>
#include <stdlib.h>

int main(int argc, char **argv) {
    const char *path = getenv("BINGEE_SWIFT_TEST_BUNDLE");
    if (path == NULL) {
        fputs("BINGEE_SWIFT_TEST_BUNDLE is required\n", stderr);
        return 2;
    }
    void *bundle = dlopen(path, RTLD_NOW | RTLD_LOCAL);
    if (bundle == NULL) {
        fprintf(stderr, "%s\n", dlerror());
        return 2;
    }
    int (*run)(int, char **) = dlsym(bundle, "main");
    if (run == NULL) {
        fprintf(stderr, "%s\n", dlerror());
        return 2;
    }
    return run(argc, argv);
}
