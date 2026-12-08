package main

import (
	"bytes"
	"encoding/json"
	"fmt"
	"sort"
	"strconv"

	"go.opentelemetry.io/collector/pdata/pprofile"
)

type object = map[string]any

func asList(v any) []any {
	if v == nil {
		return nil
	}
	return v.([]any)
}

func asIndex(v any) int {
	if v == nil {
		return 0
	}
	n, err := strconv.Atoi(string(v.(json.Number)))
	must(err)
	return n
}

func canonicalJSON(v any) []byte {
	p, err := json.Marshal(v)
	must(err)
	return p
}

var referenceTables = map[string]string{
	"stackIndex": "stackTable", "locationIndices": "locationTable",
	"mappingIndex": "mappingTable", "functionIndex": "functionTable",
	"linkIndex": "linkTable", "attributeIndices": "attributeTable",
	"keyStrindex": "stringTable", "stringValueStrindex": "stringTable",
	"typeStrindex": "stringTable", "unitStrindex": "stringTable",
	"filenameStrindex": "stringTable", "nameStrindex": "stringTable",
	"systemNameStrindex": "stringTable",
}

var resolvedNames = map[string]string{
	"stackIndex": "stack", "locationIndices": "locations", "mappingIndex": "mapping",
	"functionIndex": "function", "linkIndex": "link", "attributeIndices": "attributes",
	"keyStrindex": "key", "stringValueStrindex": "stringValue", "typeStrindex": "type",
	"unitStrindex": "unit", "filenameStrindex": "filename", "nameStrindex": "name",
	"systemNameStrindex": "systemName",
}

// expand consumes JSON emitted by the Go Collector after it reads each protobuf
// export. It resolves original dictionary indices without involving MoonBit.
func expand(v any, dict object, parent string) any {
	switch current := v.(type) {
	case []any:
		items := make([]any, len(current))
		for i, item := range current {
			items[i] = expand(item, dict, parent)
		}
		switch parent {
		case "resourceProfiles", "scopeProfiles", "profiles", "samples", "attributes", "kvlistValues":
			sort.Slice(items, func(i, j int) bool {
				return bytes.Compare(canonicalJSON(items[i]), canonicalJSON(items[j])) < 0
			})
		}
		return items
	case object:
		out := object{}
		for field, item := range current {
			if refTable, ok := referenceTables[field]; ok {
				table := asList(dict[refTable])
				name := resolvedNames[field]
				resolve := func(index int) any {
					if index < 0 || index >= len(table) {
						must(fmt.Errorf("%s index %d is out of range", refTable, index))
					}
					return expand(table[index], dict, refTable)
				}
				if indices, ok := item.([]any); ok {
					list := make([]any, len(indices))
					for j, n := range indices {
						list[j] = resolve(asIndex(n))
					}
					out[name] = expand(list, object{}, name)
				} else if n := asIndex(item); n != 0 || field == "stringValueStrindex" {
					out[name] = resolve(n)
				}
			} else {
				label := field
				if parent == "kvlistValue" && field == "values" {
					label = "kvlistValues"
				}
				out[field] = expand(item, dict, label)
			}
		}
		return out
	default:
		return v
	}
}

func snapshot(paths []string) []byte {
	resources := make([]any, 0)
	for _, file := range paths {
		p := load(file)
		data, err := (&pprofile.JSONMarshaler{}).MarshalProfiles(p)
		must(err)
		var root object
		decoder := json.NewDecoder(bytes.NewReader(data))
		decoder.UseNumber()
		must(decoder.Decode(&root))
		dict, _ := root["dictionary"].(object)
		for _, item := range asList(root["resourceProfiles"]) {
			resources = append(resources, expand(item, dict, "resourceProfiles"))
		}
	}
	return canonicalJSON(expand(resources, object{}, "resourceProfiles"))
}
