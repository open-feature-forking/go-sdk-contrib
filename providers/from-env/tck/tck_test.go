//go:build tck

package tck

import (
	"fmt"
	"testing"
)

func TestFakeConformance(t *testing.T) {
	fmt.Println("tck [fake]: conformance: failed, 1 scenario(s): 0 passed, 1 failed, 0 skipped")
	t.Error("a failing scenario, on purpose")
}
