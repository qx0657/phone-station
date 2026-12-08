//go:build !linux

package main

import "os/exec"

func bindToParent(_ *exec.Cmd) {}
