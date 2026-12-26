#include <Python/Python.h>
#import "PhoneTransport.h"
#import "PythonBootstrap.h"

static const NSUInteger phoneResponseLimit = 2 * 1024 * 1024;

// Delegate state belongs to a single task, including callbacks delivered after cancellation.
@interface PhoneTransfer : NSObject <NSURLSessionDataDelegate>
@property (nonatomic, strong) dispatch_semaphore_t finished;
@property (nonatomic, strong) NSMutableData *bytes;
@property (nonatomic, copy) NSString *retryAfter;
@property (nonatomic) NSInteger status;
@property (nonatomic) int64_t expected;
@end

@implementation PhoneTransfer
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task
 willPerformHTTPRedirection:(NSHTTPURLResponse *)response newRequest:(NSURLRequest *)request
 completionHandler:(void (^)(NSURLRequest * _Nullable))completionHandler {
    completionHandler(nil);
}

- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task
 didReceiveResponse:(NSURLResponse *)response completionHandler:(void (^)(NSURLSessionResponseDisposition))completionHandler {
    if (![response isKindOfClass:NSHTTPURLResponse.class]) {
        completionHandler(NSURLSessionResponseCancel);
        return;
    }
    NSHTTPURLResponse *http = (NSHTTPURLResponse *)response;
    self.status = http.statusCode;
    if (self.status == 429 || self.status == 503) {
        NSString *value = [http valueForHTTPHeaderField:@"Retry-After"];
        if (value.length <= 64) self.retryAfter = value;
    }
    // Preserve HTTP rejection/limiting status even if its body is huge or truncated.
    if (self.status != 200) {
        completionHandler(NSURLSessionResponseCancel);
        return;
    }
    // URLSession may transparently decompress a payload; count actual bytes too.
    self.expected = [http valueForHTTPHeaderField:@"Content-Encoding"].length ? -1 : response.expectedContentLength;
    if (self.expected > (int64_t)phoneResponseLimit) {
        self.status = 413;
        completionHandler(NSURLSessionResponseCancel);
        return;
    }
    self.bytes = [NSMutableData data];
    completionHandler(NSURLSessionResponseAllow);
}

- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveData:(NSData *)chunk {
    if (self.status != 200) return;
    if (chunk.length > phoneResponseLimit - self.bytes.length) {
        self.status = 413;
        self.bytes = nil;
        [task cancel];
        return;
    }
    [self.bytes appendData:chunk];
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    if (self.status == 200 && (error || (self.expected >= 0 && self.expected != (int64_t)self.bytes.length))) {
        self.status = 0;
        self.bytes = nil;
    }
    dispatch_semaphore_signal(self.finished);
}
@end

// One synchronous client invocation on a dedicated queue, never the UI thread.
// Only the vehicle service can reuse a connection. SMS keeps a fresh session.
static NSURLSession *phoneSession(void) {
    NSURLSessionConfiguration *config = NSURLSessionConfiguration.ephemeralSessionConfiguration;
    config.URLCache = nil;
    config.HTTPCookieStorage = nil;
    config.HTTPShouldSetCookies = NO;
    config.URLCredentialStorage = nil;
    config.waitsForConnectivity = NO;
    config.timeoutIntervalForResource = 12;
    return [NSURLSession sessionWithConfiguration:config];
}

@interface PhoneExchange ()
@property (atomic) BOOL cancelled;
@property (atomic, strong) NSURLSessionDataTask *activeTask;
@property (nonatomic) NSTimeInterval deadline;
@end

@implementation PhoneExchange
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
        static NSURLSession *vehicleSession;
        static dispatch_once_t once;
        dispatch_once(&once, ^{ vehicleSession = phoneSession(); });
        BOOL pooled = [url.host isEqual:@"snc-tsp-api.zeekrlife.com"];
        NSURLSession *session = pooled ? vehicleSession : phoneSession();
        PhoneTransfer *transfer = [PhoneTransfer new];
        transfer.finished = done;
        NSURLSessionDataTask *task = [session dataTaskWithRequest:request];
        task.delegate = transfer;
        exchange.activeTask = task;
        if (exchange.cancelled) [task cancel]; else [task resume];
        BOOL timedOut = !task || dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(MIN(left, 12.0)*NSEC_PER_SEC)));
        if (timedOut) [task cancel];
        exchange.activeTask = nil;
        if (!pooled) [session finishTasksAndInvalidate];
        if (timedOut || !transfer.status) return PyErr_Format(PyExc_OSError, "network");
        NSInteger code = transfer.status;
        NSData *data = transfer.bytes;
        if (transfer.retryAfter.length) return Py_BuildValue("(iy#s)", (int)code, "", (Py_ssize_t)0, transfer.retryAfter.UTF8String);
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
    return reply;
}
@end
