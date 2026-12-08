package main

import (
	"os"

	"google.golang.org/protobuf/proto"
	"google.golang.org/protobuf/reflect/protodesc"
	"google.golang.org/protobuf/types/descriptorpb"
	"google.golang.org/protobuf/types/dynamicpb"
)

// Normalize the numeric repeated fields with Google's descriptor-driven
// protobuf decoder. Other fields pass through as unknown wire data.
// Collector pdata v1.71.0 overwrites earlier timestamp segments on packed
// input, so that codec consumes the normalized wire for semantic comparison.
func canonicalWire(input, output string) {
	const message = descriptorpb.FieldDescriptorProto_TYPE_MESSAGE
	const i32 = descriptorpb.FieldDescriptorProto_TYPE_INT32
	const i64 = descriptorpb.FieldDescriptorProto_TYPE_INT64
	const fixed64 = descriptorpb.FieldDescriptorProto_TYPE_FIXED64
	field := func(name string, number int32, kind descriptorpb.FieldDescriptorProto_Type, target string, repeated bool) *descriptorpb.FieldDescriptorProto {
		label := descriptorpb.FieldDescriptorProto_LABEL_OPTIONAL
		if repeated {
			label = descriptorpb.FieldDescriptorProto_LABEL_REPEATED
		}
		f := &descriptorpb.FieldDescriptorProto{
			Name: proto.String(name), Number: proto.Int32(number), Type: kind.Enum(), Label: label.Enum(),
		}
		if target != "" {
			f.TypeName = proto.String(".otelprofinterop." + target)
		}
		return f
	}
	msg := func(name string, fields ...*descriptorpb.FieldDescriptorProto) *descriptorpb.DescriptorProto {
		return &descriptorpb.DescriptorProto{Name: proto.String(name), Field: fields}
	}
	spec := &descriptorpb.FileDescriptorProto{
		Name: proto.String("otelprof_wire_probe.proto"), Package: proto.String("otelprofinterop"),
		Syntax: proto.String("proto3"),
		MessageType: []*descriptorpb.DescriptorProto{
			msg("Request", field("resource_profiles", 1, message, "ResourceProfiles", true),
				field("dictionary", 2, message, "Dictionary", false)),
			msg("ResourceProfiles", field("scope_profiles", 2, message, "ScopeProfiles", true)),
			msg("ScopeProfiles", field("profiles", 2, message, "Profile", true)),
			msg("Profile", field("samples", 2, message, "Sample", true),
				field("attribute_indices", 11, i32, "", true)),
			msg("Sample", field("attribute_indices", 2, i32, "", true),
				field("values", 4, i64, "", true), field("timestamps_unix_nano", 5, fixed64, "", true)),
			msg("Dictionary", field("mapping_table", 1, message, "Mapping", true),
				field("location_table", 2, message, "Location", true),
				field("stack_table", 7, message, "Stack", true)),
			msg("Mapping", field("attribute_indices", 5, i32, "", true)),
			msg("Location", field("attribute_indices", 4, i32, "", true)),
			msg("Stack", field("location_indices", 1, i32, "", true)),
		},
	}
	descriptor, err := protodesc.NewFile(spec, nil)
	must(err)
	request := dynamicpb.NewMessage(descriptor.Messages().ByName("Request"))
	wire, err := os.ReadFile(input)
	must(err)
	must(proto.Unmarshal(wire, request))
	wire, err = proto.Marshal(request)
	must(err)
	must(os.WriteFile(output, wire, 0600))
}
