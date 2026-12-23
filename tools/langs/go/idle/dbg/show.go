package dbg

import (
	"reflect"
	"sort"
	"strconv"
	"strings"
)

func typeName(t reflect.Type) string {
	s := t.String()
	if s == "interface {}" {
		return "any"
	}
	return strings.ReplaceAll(strings.ReplaceAll(s, "main.", ""), "interface {}", "any")
}

// a value as text, like you'd write it: P{X: 1, Y: 2}, [1, 2, 3], map["a": 1]
func show(v reflect.Value) (s string) {
	defer func() {
		if e := recover(); e != nil {
			s = "?"
		}
	}()
	return text(v, 0, map[uintptr]bool{})
}

// the types of the standard library that say what they are better than their fields do (time.Duration, big.Int, errors…)
func said(v reflect.Value) (string, bool) {
	if !v.CanInterface() {
		return "", false
	}
	x := v.Interface()
	if e, ok := x.(error); ok {
		if v.Kind() == reflect.Pointer && v.IsNil() {
			return "nil", true
		}
		t := v.Type()
		for t.Kind() == reflect.Pointer {
			t = t.Elem()
		}
		return typeName(t) + "(" + strconv.Quote(cut(e.Error())) + ")", true
	}
	t := v.Type()
	for t.Kind() == reflect.Pointer {
		if v.IsNil() {
			return "nil", true
		}
		t = t.Elem()
	}
	if mine(t) {
		return "", false
	}
	if x, ok := x.(interface{ String() string }); ok {
		return cut(x.String()), true
	}
	if v.CanAddr() && v.Addr().CanInterface() {
		if x, ok := v.Addr().Interface().(interface{ String() string }); ok {
			return cut(x.String()), true
		}
	}
	return "", false
}

// is it a type of the program (or one without a name)?
func mine(t reflect.Type) bool {
	p := t.PkgPath()
	return p == "" || p == mainPkg || pkgs[p] != nil && len(pkgs[p].types) > 0
}

func cut(s string) string {
	if len(s) > 300 {
		return s[:300] + "…"
	}
	return s
}

func text(v reflect.Value, depth int, seen map[uintptr]bool) string {
	if !v.IsValid() {
		return "nil"
	}
	if v.Kind() != reflect.Interface {
		if s, ok := said(v); ok {
			return s
		}
	}
	switch v.Kind() {
	case reflect.Bool:
		return strconv.FormatBool(v.Bool())
	case reflect.Int32:
		if n := v.Int(); v.Type().Name() == "int32" && n > 31 && n < 0x10ffff && strconv.IsPrint(rune(n)) {
			return strconv.FormatInt(n, 10) + " " + strconv.QuoteRune(rune(n))
		}
		return strconv.FormatInt(v.Int(), 10)
	case reflect.Int, reflect.Int8, reflect.Int16, reflect.Int64:
		return strconv.FormatInt(v.Int(), 10)
	case reflect.Uint, reflect.Uint8, reflect.Uint16, reflect.Uint32, reflect.Uint64, reflect.Uintptr:
		return strconv.FormatUint(v.Uint(), 10)
	case reflect.Float32:
		return strconv.FormatFloat(v.Float(), 'g', -1, 32)
	case reflect.Float64:
		return strconv.FormatFloat(v.Float(), 'g', -1, 64)
	case reflect.Complex64, reflect.Complex128:
		return strconv.FormatComplex(v.Complex(), 'g', -1, 128)
	case reflect.String:
		return strconv.Quote(cut(v.String()))
	case reflect.Interface:
		if v.IsNil() {
			return "nil"
		}
		return text(v.Elem(), depth, seen)
	case reflect.Func:
		if v.IsNil() {
			return "nil"
		}
		return typeName(v.Type())
	case reflect.Chan:
		if v.IsNil() {
			return "nil"
		}
		return "chan (" + strconv.Itoa(v.Len()) + " of " + strconv.Itoa(v.Cap()) + ")"
	case reflect.UnsafePointer:
		return "0x" + strconv.FormatUint(uint64(v.Pointer()), 16)
	case reflect.Pointer:
		if v.IsNil() {
			return "nil"
		}
		p := v.Pointer()
		if seen[p] {
			return "&{…}"
		}
		seen[p] = true
		s := "&" + text(v.Elem(), depth, seen)
		delete(seen, p)
		return s
	}
	if depth > 3 {
		return "{…}"
	}
	var out []string
	switch v.Kind() {
	case reflect.Slice, reflect.Array:
		if v.Kind() == reflect.Slice {
			if v.IsNil() {
				return "nil"
			}
			if v.Len() > 0 {
				p := v.Pointer() | 1<<62
				if seen[p] && depth > 0 {
					return "[…]"
				}
				seen[p] = true
				defer delete(seen, p)
			}
			if v.Type().Elem().Kind() == reflect.Uint8 && v.Len() > 3 && printable(v.Bytes()) {
				return "[]byte(" + strconv.Quote(cut(string(v.Bytes()))) + ")"
			}
		}
		for i := 0; i < v.Len(); i++ {
			if i == 50 {
				out = append(out, "… "+strconv.Itoa(v.Len())+" in all")
				break
			}
			out = append(out, text(v.Index(i), depth+1, seen))
		}
		return "[" + strings.Join(out, ", ") + "]"
	case reflect.Map:
		if v.IsNil() {
			return "nil"
		}
		p := v.Pointer()
		if seen[p] {
			return "map[…]"
		}
		seen[p] = true
		defer delete(seen, p)
		keys := v.MapKeys()
		sort.Slice(keys, func(i, j int) bool { return less(keys[i], keys[j]) })
		for i, k := range keys {
			if i == 50 {
				out = append(out, "… "+strconv.Itoa(len(keys))+" in all")
				break
			}
			out = append(out, text(k, depth+1, seen)+": "+text(v.MapIndex(k), depth+1, seen))
		}
		return "map[" + strings.Join(out, ", ") + "]"
	case reflect.Struct:
		t := v.Type()
		if !mine(t) {
			// sync.Mutex, bufio.Reader…: what is inside says nothing
			shown := false
			for i := 0; i < t.NumField(); i++ {
				shown = shown || t.Field(i).IsExported()
			}
			if !shown {
				return typeName(t) + "{…}"
			}
		}
		for i := 0; i < v.NumField(); i++ {
			if i == 50 {
				out = append(out, "…")
				break
			}
			out = append(out, t.Field(i).Name+": "+text(v.Field(i), depth+1, seen))
		}
		n := typeName(t)
		if t.Name() == "" {
			n = "struct"
		}
		return n + "{" + strings.Join(out, ", ") + "}"
	}
	return "?"
}

func printable(b []byte) bool {
	if len(b) > 300 {
		b = b[:300]
	}
	for _, c := range b {
		if c < 32 && c != '\n' && c != '\t' && c != '\r' {
			return false
		}
	}
	return true
}

func less(a, b reflect.Value) bool {
	for a.Kind() == reflect.Interface && !a.IsNil() {
		a = a.Elem()
	}
	for b.Kind() == reflect.Interface && !b.IsNil() {
		b = b.Elem()
	}
	if a.Kind() == b.Kind() {
		switch {
		case a.CanInt():
			return a.Int() < b.Int()
		case a.CanUint():
			return a.Uint() < b.Uint()
		case a.CanFloat():
			return a.Float() < b.Float()
		case a.Kind() == reflect.String:
			return a.String() < b.String()
		}
	}
	return text(a, 0, map[uintptr]bool{}) < text(b, 0, map[uintptr]bool{})
}
