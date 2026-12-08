package main

import (
	"fmt"
	"os"
	"path/filepath"

	"go.opentelemetry.io/collector/pdata/pcommon"
	"go.opentelemetry.io/collector/pdata/pprofile"
)

func must(err error) {
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
}

func load(path string) pprofile.Profiles {
	data, err := os.ReadFile(path)
	must(err)
	profiles, err := (&pprofile.ProtoUnmarshaler{}).UnmarshalProfiles(data)
	must(err)
	return profiles
}

func save(path string, profiles pprofile.Profiles) {
	data, err := (&pprofile.ProtoMarshaler{}).MarshalProfiles(profiles)
	must(err)
	must(os.WriteFile(path, data, 0644))
}

func newProfiles() pprofile.Profiles {
	p := pprofile.NewProfiles()
	d := p.Dictionary()
	d.StringTable().Append("")
	d.MappingTable().AppendEmpty()
	d.LocationTable().AppendEmpty()
	d.FunctionTable().AppendEmpty()
	d.LinkTable().AppendEmpty()
	d.AttributeTable().AppendEmpty()
	d.StackTable().AppendEmpty()
	return p
}

func fixture(name string, reverse bool) pprofile.Profiles {
	p := newProfiles()
	d := p.Dictionary()
	d.StringTable().Append(name)
	if reverse {
		d.StringTable().Append("nanoseconds", "cpu")
	} else {
		d.StringTable().Append("cpu", "nanoseconds")
	}
	d.StringTable().Append("app.go", "app", "sample.kind", "count")
	link := d.LinkTable().AppendEmpty()
	link.SetTraceID(pcommon.TraceID{1, 2, 3, 4})
	link.SetSpanID(pcommon.SpanID{5, 6, 7, 8})
	attr := d.AttributeTable().AppendEmpty()
	attr.SetKeyStrindex(6)
	attr.SetUnitStrindex(7)
	attr.Value().SetStr("work")
	mapping := d.MappingTable().AppendEmpty()
	mapping.SetMemoryStart(4096)
	mapping.SetMemoryLimit(8192)
	mapping.SetFilenameStrindex(5)
	mapping.AttributeIndices().Append(1)
	fn := d.FunctionTable().AppendEmpty()
	fn.SetNameStrindex(1)
	fn.SetSystemNameStrindex(1)
	fn.SetFilenameStrindex(4)
	fn.SetStartLine(12)
	loc := d.LocationTable().AppendEmpty()
	loc.SetAddress(4100)
	loc.SetMappingIndex(1)
	loc.AttributeIndices().Append(1)
	line := loc.Lines().AppendEmpty()
	line.SetFunctionIndex(1)
	line.SetLine(15)
	line.SetColumn(2)
	common := d.FunctionTable().AppendEmpty()
	common.SetNameStrindex(5)
	common.SetFilenameStrindex(4)
	caller := d.LocationTable().AppendEmpty()
	caller.SetAddress(4200)
	caller.SetMappingIndex(1)
	caller.Lines().AppendEmpty().SetFunctionIndex(2)
	d.StackTable().AppendEmpty().LocationIndices().Append(1, 2)
	r := p.ResourceProfiles().AppendEmpty()
	r.SetSchemaUrl("https://example.com/resource")
	r.Resource().Attributes().PutStr("service.name", "svc-"+name)
	nested := r.Resource().Attributes().PutEmptySlice("nested")
	nested.AppendEmpty().SetEmptyMap().PutStr("route", name)
	nested.AppendEmpty().SetStr("tail")
	s := r.ScopeProfiles().AppendEmpty()
	s.SetSchemaUrl("https://example.com/scope")
	s.Scope().SetName("otelprof-test")
	s.Scope().SetVersion("1")
	s.Scope().Attributes().PutStr("scope.key", "scope-"+name)
	s.Scope().Attributes().PutEmptyBytes("scope.bytes").FromRaw([]byte{0, 0x80, 0xff, 0x5c})
	profile := s.Profiles().AppendEmpty()
	if reverse {
		profile.SampleType().SetTypeStrindex(3)
		profile.SampleType().SetUnitStrindex(2)
	} else {
		profile.SampleType().SetTypeStrindex(2)
		profile.SampleType().SetUnitStrindex(3)
	}
	profile.PeriodType().SetTypeStrindex(profile.SampleType().TypeStrindex())
	profile.PeriodType().SetUnitStrindex(profile.SampleType().UnitStrindex())
	profile.SetPeriod(10)
	profile.SetTime(1800000000000000000)
	profile.SetDurationNano(100)
	profile.AttributeIndices().Append(1)
	for range 2 {
		sample := profile.Samples().AppendEmpty()
		sample.SetStackIndex(1)
		sample.SetLinkIndex(1)
		sample.AttributeIndices().Append(1)
		sample.Values().Append(9007199254740993)
		sample.TimestampsUnixNano().Append(1800000000000000001)
	}
	return p
}

func main() {
	if len(os.Args) < 3 {
		must(fmt.Errorf("usage: interop fixtures DIR | merge OUTPUT INPUT... | dump INPUT | snapshot INPUT... | capture|capture-heap RAW_PPROF OUTPUT | canonical-wire INPUT OUTPUT"))
	}
	switch os.Args[1] {
	case "fixtures":
		must(os.MkdirAll(os.Args[2], 0755))
		save(filepath.Join(os.Args[2], "a.pb"), fixture("parse", false))
		save(filepath.Join(os.Args[2], "b.pb"), fixture("render", true))
	case "merge":
		if len(os.Args) < 4 {
			must(fmt.Errorf("merge requires at least one input"))
		}
		merged := load(os.Args[3])
		for _, path := range os.Args[4:] {
			must(load(path).MergeTo(merged))
		}
		save(os.Args[2], merged)
	case "canonical-wire":
		if len(os.Args) != 4 {
			must(fmt.Errorf("canonical-wire requires INPUT and OUTPUT paths"))
		}
		canonicalWire(os.Args[2], os.Args[3])
	case "snapshot":
		fmt.Println(string(snapshot(os.Args[2:])))
	case "capture", "capture-heap":
		if len(os.Args) != 4 {
			must(fmt.Errorf("capture requires RAW_PPROF and OUTPUT paths"))
		}
		if os.Args[1] == "capture-heap" {
			captureHeap(os.Args[2], os.Args[3])
		} else {
			capture(os.Args[2], os.Args[3])
		}
	case "dump":
		bytes, err := (&pprofile.JSONMarshaler{}).MarshalProfiles(load(os.Args[2]))
		must(err)
		fmt.Println(string(bytes))
	default:
		must(fmt.Errorf("unknown command %q", os.Args[1]))
	}
}
