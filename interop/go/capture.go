package main

import (
	"crypto/sha256"
	"fmt"
	"os"
	"runtime"
	"runtime/pprof"
	"time"

	pprofdata "github.com/google/pprof/profile"
	"go.opentelemetry.io/collector/pdata/pcommon"
	"go.opentelemetry.io/collector/pdata/pprofile"
)

//go:noinline
func burnCPU(deadline time.Time, seed [32]byte) [32]byte {
	for time.Now().Before(deadline) {
		for range 2048 {
			seed = sha256.Sum256(seed[:])
		}
	}
	return seed
}

func capture(profilePath, output string) {
	raw, err := os.Create(profilePath)
	must(err)
	must(pprof.StartCPUProfile(raw))
	seed := burnCPU(time.Now().Add(450*time.Millisecond), [32]byte{})
	pprof.StopCPUProfile()
	must(raw.Close())
	if seed == [32]byte{} {
		must(fmt.Errorf("unexpected SHA-256 workload result"))
	}

	convertCapture(profilePath, output, "cpu", "otelprof-cpu-example")
}

//go:noinline
func heapPayload() [][]byte {
	blocks := make([][]byte, 128)
	for i := range blocks {
		blocks[i] = make([]byte, 64*1024)
		blocks[i][0] = byte(i)
	}
	return blocks
}

func captureHeap(profilePath, output string) {
	runtime.MemProfileRate = 16 * 1024
	blocks := heapPayload()
	runtime.GC()
	raw, err := os.Create(profilePath)
	must(err)
	must(pprof.Lookup("heap").WriteTo(raw, 0))
	must(raw.Close())
	runtime.KeepAlive(blocks)
	convertCapture(profilePath, output, "inuse_space", "otelprof-heap-example")
}

func convertCapture(profilePath, output, sampleType, service string) {
	file, err := os.Open(profilePath)
	must(err)
	source, err := pprofdata.Parse(file)
	must(err)
	must(file.Close())
	payload, err := os.ReadFile(profilePath)
	must(err)

	p := newProfiles()
	d := p.Dictionary()
	intern := func(text string) int32 {
		i, err := pprofile.SetString(d.StringTable(), text)
		must(err)
		return i
	}
	mappings := map[uint64]int32{}
	for _, row := range source.Mapping {
		mappings[row.ID] = int32(d.MappingTable().Len())
		item := d.MappingTable().AppendEmpty()
		item.SetMemoryStart(row.Start)
		item.SetMemoryLimit(row.Limit)
		item.SetFileOffset(row.Offset)
		item.SetFilenameStrindex(intern(row.File))
	}
	functions := map[uint64]int32{}
	for _, row := range source.Function {
		functions[row.ID] = int32(d.FunctionTable().Len())
		item := d.FunctionTable().AppendEmpty()
		item.SetNameStrindex(intern(row.Name))
		item.SetSystemNameStrindex(intern(row.SystemName))
		item.SetFilenameStrindex(intern(row.Filename))
		item.SetStartLine(row.StartLine)
	}
	locations := map[uint64]int32{}
	for _, row := range source.Location {
		locations[row.ID] = int32(d.LocationTable().Len())
		item := d.LocationTable().AppendEmpty()
		item.SetAddress(row.Address)
		if row.Mapping != nil {
			item.SetMappingIndex(mappings[row.Mapping.ID])
		}
		for _, line := range row.Line {
			if line.Function != nil {
				target := item.Lines().AppendEmpty()
				target.SetFunctionIndex(functions[line.Function.ID])
				target.SetLine(line.Line)
				target.SetColumn(line.Column)
			}
		}
	}
	r := p.ResourceProfiles().AppendEmpty()
	r.Resource().Attributes().PutStr("service.name", service)
	scope := r.ScopeProfiles().AppendEmpty()
	scope.Scope().SetName("Go runtime/pprof")
	profile := scope.Profiles().AppendEmpty()
	selected := -1
	for i, item := range source.SampleType {
		if item.Type == sampleType {
			selected = i
			profile.SampleType().SetTypeStrindex(intern(item.Type))
			profile.SampleType().SetUnitStrindex(intern(item.Unit))
			break
		}
	}
	if selected < 0 || len(source.Sample) == 0 {
		must(fmt.Errorf("runtime capture has no %s samples", sampleType))
	}
	profile.SetTime(pcommon.Timestamp(source.TimeNanos))
	profile.SetDurationNano(uint64(source.DurationNanos))
	profile.SetPeriod(source.Period)
	if source.PeriodType != nil {
		profile.PeriodType().SetTypeStrindex(intern(source.PeriodType.Type))
		profile.PeriodType().SetUnitStrindex(intern(source.PeriodType.Unit))
	}
	profile.SetOriginalPayloadFormat("pprof")
	profile.OriginalPayload().FromRaw(payload)
	for _, row := range source.Sample {
		if len(row.Location) == 0 {
			must(fmt.Errorf("runtime capture contains a sample without locations"))
		}
		n := int32(d.StackTable().Len())
		stack := d.StackTable().AppendEmpty()
		for _, location := range row.Location {
			stack.LocationIndices().Append(locations[location.ID])
		}
		sample := profile.Samples().AppendEmpty()
		sample.SetStackIndex(n)
		sample.Values().Append(row.Value[selected])
	}
	save(output, p)
}
