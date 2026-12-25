//go:build !curlrt && curlfp

package curlfp

/*
#include "backend_api.h"
#include "backend_linked_curlfp_impl.h"
*/
import "C"

func ensureBackend() {}

func BackendKind() string { return "linked-curlfp" }
