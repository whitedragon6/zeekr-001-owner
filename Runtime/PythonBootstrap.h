#pragma once
#include <stdbool.h>

// Call before PyGILState_Ensure(). The interpreter stays alive for the process.
bool PhonePythonStart(void);
