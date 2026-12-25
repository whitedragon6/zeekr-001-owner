#include <Python/Python.h>
#import "PhoneTransport.h"
#import "PythonBootstrap.h"

// One synchronous client invocation on a dedicated queue, never the UI thread.
// Network transport stays in Foundation so ATS and the system trust store apply.
@interface PhoneExchange () <NSURLSessionTaskDelegate>
@property (atomic, strong) NSURLSession *session;
@property (atomic) BOOL cancelled;
@property (atomic, strong) NSURLSessionDataTask *activeTask;
@property (nonatomic) NSTimeInterval deadline;
@end

@implementation PhoneExchange
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task
 willPerformHTTPRedirection:(NSHTTPURLResponse *)response newRequest:(NSURLRequest *)request
 completionHandler:(void (^)(NSURLRequest * _Nullable))completionHandler {
    completionHandler(nil);
}

- (void)cancel {
    self.cancelled = YES;
    [self.activeTask cancel];
}

static PyObject *phoneRequest(PyObject *module, PyObject *args) {
    const char *method, *endpoint;
    PyObject *fields, *body;
    if (!PyArg_ParseTuple(args, "ssO!O", &method, &endpoint, &PyDict_Type, &fields, &body)) return NULL;
    @autoreleasepool {
        PhoneExchange *exchange = NSThread.currentThread.threadDictionary[@"PhoneExchange"];
        NSURL *url = [NSURL URLWithString:@(endpoint)];
        NSString *verb = @(method);
        NSTimeInterval left = exchange.deadline - NSProcessInfo.processInfo.systemUptime;
        if (!exchange || exchange.cancelled || left <= 0 ||
            ![url.scheme isEqual:@"https"] || url.user || url.password || url.port || url.fragment ||
            ![@[@"api-gw-toc.zeekrlife.com", @"snc-tsp-api.zeekrlife.com"] containsObject:url.host] ||
            ![@[@"GET", @"POST"] containsObject:verb]) {
            return PyErr_Format(PyExc_OSError, "unavailable");
        }
        NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url
            cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:MIN(10.0, left)];
        request.HTTPMethod = verb;
        Py_ssize_t pos = 0;
        PyObject *k, *v;
        while (PyDict_Next(fields, &pos, &k, &v)) {
            const char *key = PyUnicode_AsUTF8(k), *value = PyUnicode_AsUTF8(v);
            if (!key || !value) return NULL;
            NSString *name = @(key), *field = @(value);
            if ([name rangeOfCharacterFromSet:NSCharacterSet.newlineCharacterSet].location != NSNotFound ||
                [field rangeOfCharacterFromSet:NSCharacterSet.newlineCharacterSet].location != NSNotFound)
                return PyErr_Format(PyExc_ValueError, "invalid header");
            if ([name caseInsensitiveCompare:@"host"] != NSOrderedSame) [request setValue:field forHTTPHeaderField:name];
        }
        if (body != Py_None) {
            if (!PyBytes_Check(body)) return PyErr_Format(PyExc_ValueError, "invalid payload");
            request.HTTPBody = [NSData dataWithBytes:PyBytes_AS_STRING(body) length:PyBytes_GET_SIZE(body)];
        }
        dispatch_semaphore_t done = dispatch_semaphore_create(0);
        __block NSInteger code = 0;
        __block NSData *data;
        NSURLSessionDataTask *task = [exchange.session dataTaskWithRequest:request
            completionHandler:^(NSData *bytes, NSURLResponse *response, NSError *error) {
                if (!error && [response isKindOfClass:NSHTTPURLResponse.class] && bytes.length <= 2*1024*1024) {
                    code = ((NSHTTPURLResponse *)response).statusCode;
                    data = bytes;
                }
                dispatch_semaphore_signal(done);
            }];
        exchange.activeTask = task;
        if (exchange.cancelled) [task cancel]; else [task resume];
        if (!task || dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(MIN(left, 12.0)*NSEC_PER_SEC))) || !code) {
            [task cancel];
            return PyErr_Format(PyExc_OSError, "network");
        }
        return Py_BuildValue("(iy#)", (int)code, data.bytes ?: "", (Py_ssize_t)data.length);
    }
}

static PyMethodDef methods[] = {{"request", phoneRequest, METH_VARARGS, NULL}, {NULL}};
static struct PyModuleDef transport = {PyModuleDef_HEAD_INIT, "phone_http", NULL, -1, methods};
static PyObject *createTransport(void) { return PyModule_Create(&transport); }

- (NSData *)performRequest:(NSData *)payload {
    static dispatch_once_t once;
    static BOOL ready;
    dispatch_once(&once, ^{
        ready = PyImport_AppendInittab("phone_http", createTransport) == 0 && PhonePythonStart();
    });
    if (!ready || self.cancelled) return nil;
    NSURLSessionConfiguration *config = NSURLSessionConfiguration.ephemeralSessionConfiguration;
    config.URLCache = nil;
    config.HTTPCookieStorage = nil;
    config.HTTPShouldSetCookies = NO;
    config.URLCredentialStorage = nil;
    config.waitsForConnectivity = NO;
    config.timeoutIntervalForResource = 12;
    self.session = [NSURLSession sessionWithConfiguration:config delegate:self delegateQueue:nil];
    self.deadline = NSProcessInfo.processInfo.systemUptime + 24;
    NSThread.currentThread.threadDictionary[@"PhoneExchange"] = self;
    PyGILState_STATE gil = PyGILState_Ensure();
    PyObject *client = PyImport_ImportModule("phone_client");
    PyObject *result = client ? PyObject_CallMethod(client, "call", "s#", payload.bytes, (Py_ssize_t)payload.length) : NULL;
    Py_ssize_t length = 0;
    const char *json = result ? PyUnicode_AsUTF8AndSize(result, &length) : NULL;
    NSData *reply = (json && length <= 262144) ? [NSData dataWithBytes:json length:length] : nil;
    Py_XDECREF(result);
    Py_XDECREF(client);
    PyErr_Clear(); // Exception text can contain credentials or request URLs.
    PyGILState_Release(gil);
    [NSThread.currentThread.threadDictionary removeObjectForKey:@"PhoneExchange"];
    self.activeTask = nil;
    [self.session invalidateAndCancel];
    self.session = nil;
    return reply;
}
@end
