// Package tz gives time.Local the time zone of the iPad (WASI doesn't have one): IDLE_TZ is a zoneinfo file in hexadecimal.
package tz

import (
	"syscall"
	"time"
)

func init() {
	s, _ := syscall.Getenv("IDLE_TZ")
	digit := func(c byte) byte {
		if c >= 'a' {
			return c - 'a' + 10
		}
		return c - '0'
	}
	data := make([]byte, len(s)/2)
	for i := range data {
		data[i] = digit(s[2*i])<<4 | digit(s[2*i+1])
	}
	if l, err := time.LoadLocationFromTZData("Local", data); err == nil {
		_ = time.Local.String() // its own start is done: it won't be written again
		*time.Local = *l
	}
}
