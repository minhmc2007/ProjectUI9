/*
 * Android bionic tags malloc pointers with 0xB4 in the top byte. HotSpot's
 * aarch64 adrp fallback builds 64-bit addresses assuming canonical pointers,
 * so it aborts with "Field too big for insn" before the JVM starts.
 *
 * Disable heap pointer tagging inside JLI_Launch, after bionic initialization
 * has finished and before the VM allocates any Thread or VM objects.
 */
extern int mallopt(int option, int value);
extern void *dlsym(void *handle, const char *symbol);

typedef int (*jli_launch_fn)(int, char **, int, char **, int, char **, int, char **,
                             unsigned char, unsigned char, unsigned char, int);

int JLI_Launch(int argc, char **argv, int jargc, char **jargv,
               int appclassc, char **appclassv, int modargc, char **modargv,
               unsigned char check_jar, unsigned char warn, unsigned char javaargs,
               int ac) {
    static jli_launch_fn real_jli;
    if (real_jli == 0) {
        mallopt(-204, 0);
        real_jli = (jli_launch_fn) dlsym((void *) -1, "JLI_Launch");
        if (real_jli == 0) {
            return 1;
        }
    }
    return real_jli(argc, argv, jargc, jargv, appclassc, appclassv, modargc, modargv,
                    check_jar, warn, javaargs, ac);
}
