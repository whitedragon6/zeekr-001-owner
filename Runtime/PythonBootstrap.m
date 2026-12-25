#import <Python/Python.h>
#import <Foundation/Foundation.h>
#import "PythonBootstrap.h"

static bool startRuntime(void) {
    PyPreConfig pre;
    PyPreConfig_InitIsolatedConfig(&pre);
    pre.utf8_mode = 1;
    if (PyStatus_Exception(Py_PreInitialize(&pre))) return false;

    PyConfig config;
    PyConfig_InitIsolatedConfig(&config);
    config.install_signal_handlers = 0;
    config.write_bytecode = 0;
    config.buffered_stdio = 0;
    config.use_system_logger = 0;
    config.site_import = 0;
    config.module_search_paths_set = 1;
    NSString *base = NSBundle.mainBundle.resourcePath;
    NSString *home = [base stringByAppendingPathComponent:@"python"];
    PyStatus status = PyConfig_SetBytesString(&config, &config.home, home.fileSystemRepresentation);
    for (NSString *relative in @[@"python/lib/python314.zip", @"python/lib/python3.14/lib-dynload",
                                  @"python/lib/python3.14/site-packages", @"app"]) {
        if (PyStatus_Exception(status)) break;
        NSString *path = [base stringByAppendingPathComponent:relative];
        wchar_t *wide = Py_DecodeLocale(path.fileSystemRepresentation, NULL);
        if (!wide) { PyConfig_Clear(&config); return false; }
        status = PyWideStringList_Append(&config.module_search_paths, wide);
        PyMem_RawFree(wide);
    }
    if (!PyStatus_Exception(status)) status = Py_InitializeFromConfig(&config);
    PyConfig_Clear(&config);
    if (PyStatus_Exception(status)) return false;
    PyEval_SaveThread();
    return true;
}

bool PhonePythonStart(void) {
    static dispatch_once_t once;
    static bool ok;
    dispatch_once(&once, ^{ ok = startRuntime(); });
    return ok;
}
