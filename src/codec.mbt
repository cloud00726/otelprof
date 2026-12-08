///|
fn Shape::wire(self : Shape) -> UInt32 {
  match self {
    I32 | U32 | I64 | U64 | Flag => 0U
    Fixed64 | F64 => 1U
    Text | Blob | Message(_) => 2U
  }
}

///|
fn Field::packed(self : Field) -> Bool {
  self.repeated && self.shape.wire() != 2U
}

///|
priv struct WireCursor {
  bytes : BytesView
  mut pos : Int32
}

///|
fn WireCursor::take(
  self : WireCursor,
  length : Int32,
  path : String,
) -> BytesView raise ProfileError {
  guard length >= 0 && length <= self.bytes.length() - self.pos else {
    raise invalid(
      "truncated_protobuf", path, "field extends beyond the message",
    )
  }
  let start = self.pos
  self.pos += length
  self.bytes[start:self.pos]
}

///|
fn WireCursor::varint(
  self : WireCursor,
  path : String,
) -> UInt64 raise ProfileError {
  let mut result = 0UL
  for shift in 0..<10 {
    let byte = self.take(1, path)[0].to_uint64()
    if shift == 9 && byte > 1UL {
      raise invalid("invalid_varint", path, "varint exceeds 64 bits")
    }
    result = result | ((byte & 127UL) << (shift * 7))
    if byte < 128UL {
      return result
    }
  }
  raise invalid("invalid_varint", path, "unterminated varint")
}

///|
fn WireCursor::delimited(
  self : WireCursor,
  path : String,
) -> BytesView raise ProfileError {
  let size = self.varint(path)
  guard size <= (self.bytes.length() - self.pos).to_uint64() else {
    raise invalid(
      "truncated_protobuf", path, "length-delimited field extends beyond the message",
    )
  }
  self.take(size.to_int(), path)
}

///|
fn guard_wire_scalar(
  cursor : WireCursor,
  shape : Shape,
  path : String,
) -> Unit raise ProfileError {
  match shape {
    I32 => {
      let n = cursor.varint(path)
      if n > 0xffffffffUL && n < 0xffffffff80000000UL {
        raise invalid(
          "integer_overflow", path, "value is outside the int32 encoding range",
        )
      }
    }
    U32 =>
      if cursor.varint(path) > 0xffffffffUL {
        raise invalid(
          "integer_overflow", path, "value is outside the uint32 range",
        )
      }
    I64 | U64 | Flag => {
      let _ = cursor.varint(path)
    }
    Fixed64 | F64 => {
      let _ = cursor.take(8, path)
    }
    Text => {
      let bytes = cursor.delimited(path)
      let _ = @utf8.decode(bytes, ignore_bom=true) catch {
        _ => raise invalid("invalid_utf8", path, "invalid UTF-8 string")
      }
    }
    Blob => {
      let _ = cursor.delimited(path)
    }
    Message(_) => abort("message fields are checked recursively")
  }
}

///|
// The request is depth zero. Each embedded message adds one level.
fn check_message_depth(path : String, depth : Int32) -> Unit raise ProfileError {
  guard depth <= 64 else {
    raise invalid("nesting_limit", path, "message nesting exceeds 64")
  }
}

///|
fn normalize_wire(
  bytes : BytesView,
  kind : MessageKind,
  path : String,
  depth : Int32,
) -> Bytes? raise ProfileError {
  check_message_depth(path, depth)
  let cursor = { bytes, pos: 0, }
  let schema = fields(kind)
  let counts = Array::make(schema.length(), 0)
  let mut oneof_seen = false
  let mut changed : @buffer.Buffer? = None
  let mut copied = 0
  while cursor.pos < bytes.length() {
    let start = cursor.pos
    let tag = cursor.varint(path)
    guard tag > 7UL && tag <= 0xffffffffUL else {
      raise invalid("invalid_tag", path, "invalid protobuf field tag")
    }
    let number = (tag >> 3).to_uint()
    let wire = (tag & 7UL).to_uint()
    let slot = schema.search_by(field => field.number == number)
    guard slot is Some(i) else {
      raise incompatible(
        "unknown_field",
        "\{path}.#\{number}",
        "field is outside the pinned schema",
      )
    }
    let field = schema[i]
    let count = counts[i]
    counts[i] = count + 1
    let field_path = child(path, field.snake)
    let location = if field.repeated {
      "\{field_path}[\{count}]"
    } else {
      field_path
    }
    if kind == AnyValue && oneof_seen {
      raise invalid(
        "oneof_conflict", location, "AnyValue must contain at most one member",
      )
    }
    oneof_seen = true
    if !field.repeated && count > 0 {
      raise incompatible(
        "duplicate_field", location, "repeated singular protobuf fields are outside the supported input subset",
      )
    }
    let expected_wire = if field.packed() { 2U } else { field.shape.wire() }
    let unpacked = field.packed() && wire == field.shape.wire()
    if wire != expected_wire && !unpacked {
      raise invalid(
        "wrong_wire_type",
        location,
        "expected wire type \{expected_wire}, got \{wire}",
      )
    }
    let replacement = match field.shape {
      Message(nested) =>
        normalize_wire(cursor.delimited(location), nested, location, depth + 1).map(body => {
            body[:]
          },
        )
      _ if unpacked => {
        let value_start = cursor.pos
        guard_wire_scalar(cursor, field.shape, location)
        Some(bytes[value_start:cursor.pos])
      }
      _ if field.packed() => {
        let packed = { bytes: cursor.delimited(location), pos: 0, }
        while packed.pos < packed.bytes.length() {
          guard_wire_scalar(packed, field.shape, location)
        }
        None
      }
      _ => {
        guard_wire_scalar(cursor, field.shape, location)
        None
      }
    }
    if replacement is Some(body) {
      let writer = match changed {
        Some(writer) => writer
        None => {
          let writer = @buffer.Buffer()
          changed = Some(writer)
          writer
        }
      }
      writer.write_bytesview(bytes[copied:start])
      // Each unpacked element becomes a one-element packed segment in place.
      // Containing messages are rebuilt only when a descendant changes size.
      writer.write_leb128((field.number << 3) | 2U)
      writer.write_leb128(body.length().reinterpret_as_uint())
      writer.write_bytesview(body)
      copied = cursor.pos
    }
  }
  changed.map(writer => {
    writer.write_bytesview(bytes[copied:])
    writer.to_bytes()
  })
}

///|
fn fix_generated_json(json : Json, kind : MessageKind) -> Json raise {
  let result : Map[String, Json] = Map([])
  let obj = object(json)
  for field in fields(kind) {
    if obj.get(field.camel) is Some(value) {
      let normalized = match field.shape {
        Message(nested) if field.repeated =>
          Json::array(
            array(value).map(item => fix_generated_json(item, nested)),
          )
        Message(nested) => fix_generated_json(value, nested)
        F64 if value is Number(number, ..) &&
          number.reinterpret_as_uint64() == 0x8000000000000000UL =>
          Json::number(number, repr="-0")
        Blob if kind == AnyValue => {
          let bytes : Bytes = @json.from_json(value)
          Json::string(@base64.encode(bytes[:]))
        }
        _ => value
      }
      if !(field.shape is Message(_) &&
        !field.repeated &&
        kind != AnyValue &&
        normalized == Json::empty_object()) {
        result[field.camel] = normalized
      }
    }
  }
  Json::object(result)
}

///|
fn write_scalar(
  writer : &@pb.Writer,
  shape : Shape,
  value : Json,
  path : String,
  depth : Int32,
) -> Unit raise {
  match shape {
    I32 =>
      @pb.write_int32(writer, @string.parse_int(decimal_integer(value, path)))
    U32 =>
      @pb.write_uint32(writer, @string.parse_uint(decimal_integer(value, path)))
    I64 =>
      @pb.write_int64(writer, @string.parse_int64(decimal_integer(value, path)))
    U64 =>
      @pb.write_uint64(
        writer,
        @string.parse_uint64(decimal_integer(value, path)),
      )
    Fixed64 =>
      @pb.write_fixed64(
        writer,
        @string.parse_uint64(decimal_integer(value, path)),
      )
    F64 => {
      let number : Double = match value {
        String("NaN" | "Infinity" | "-Infinity") => @json.from_json(value)
        String(text) => {
          let parsed = @string.parse_double(text)
          if parsed.is_inf() || parsed.is_nan() {
            raise incompatible("invalid_double", path, "invalid finite double")
          }
          parsed
        }
        _ => @json.from_json(value)
      }
      @pb.write_double(writer, number)
    }
    Flag => @pb.write_bool(writer, @json.from_json(value))
    Text => @pb.write_string(writer, @json.from_json(value))
    Blob => {
      let text : String = @json.from_json(value)
      let bytes = json_blob(text, path)
      @pb.write_bytes(writer, bytes)
    }
    Message(kind) =>
      @pb.write_bytes(writer, json_wire(value, kind, path, depth + 1))
  }
}

///|
fn json_wire(
  json : Json,
  kind : MessageKind,
  path : String,
  depth : Int32,
) -> Bytes raise {
  check_message_depth(path, depth)
  guard json is Object(obj) else {
    raise incompatible("invalid_json_value", path, "expected an object")
  }
  let writer = @buffer.Buffer()
  let schema = fields(kind)
  let resolved : Map[UInt32, Json] = Map([])
  for key, value in obj {
    guard schema
      .iter()
      .find_first(field => field.snake == key || field.camel == key)
      is Some(field) else {
      raise incompatible(
        "unknown_field",
        child(path, key),
        "field is outside the pinned schema",
      )
    }
    if resolved.contains(field.number) {
      raise incompatible(
        "duplicate_field",
        child(path, key),
        "duplicate JSON field alias",
      )
    }
    resolved[field.number] = value
  }
  let mut oneof_seen = false
  for field in schema {
    guard resolved.get(field.number) is Some(value) && !(value is Null) else {
      continue
    }
    let field_path = child(path, field.snake)
    if kind == AnyValue && oneof_seen {
      raise invalid(
        "oneof_conflict", field_path, "AnyValue must contain at most one member",
      )
    }
    oneof_seen = true
    if field.repeated {
      guard value is Array(items) else {
        raise incompatible(
          "invalid_json_value", field_path, "expected an array",
        )
      }
      if field.packed() {
        if !items.is_empty() {
          let packed = @buffer.Buffer()
          for i, item in items {
            write_json_field(
              packed,
              field.shape,
              item,
              "\{field_path}[\{i}]",
              depth,
            )
          }
          @pb.write_tag(writer, (field.number, 2U))
          @pb.write_bytes(writer, packed.to_bytes())
        }
      } else {
        for i, item in items {
          @pb.write_tag(writer, (field.number, field.shape.wire()))
          write_json_field(
            writer,
            field.shape,
            item,
            "\{field_path}[\{i}]",
            depth,
          )
        }
      }
    } else {
      @pb.write_tag(writer, (field.number, field.shape.wire()))
      write_json_field(writer, field.shape, value, field_path, depth)
    }
  }
  writer.to_bytes()
}

///|
fn write_json_field(
  writer : &@pb.Writer,
  shape : Shape,
  value : Json,
  path : String,
  depth : Int32,
) -> Unit raise {
  write_scalar(writer, shape, value, path, depth) catch {
    Structural(d) => raise Structural(d)
    FormatError(d) => raise FormatError(d)
    _ =>
      raise incompatible(
        "invalid_json_value", path, "invalid value or numeric range",
      )
  }
}

///|
fn parse_request(bytes : Bytes, path : String) -> Export raise ProfileError {
  let request = @otlp.ExportProfilesServiceRequest::read(
    @pb.BytesReader::from_bytes(bytes),
  ) catch {
    error =>
      raise invalid(
        "invalid_protobuf",
        path,
        "protobuf decoder failed: \{error}",
      )
  }
  let json = fix_generated_json(request.to_json(), ExportProfilesServiceRequest) catch {
    _ =>
      raise incompatible(
        "codec_conversion", path, "upstream codec emitted an unrepresentable field",
      )
  }
  { root: object(json), }
}

///|
/// Decode a pinned-version export. Structural reference checks are performed by validate.
pub fn decode(
  bytes : Bytes,
  format : Format,
  limits~ : Limits = Limits::default(),
  path~ : String = "input[0]",
) -> Export raise ProfileError {
  if bytes.length() > limits.max_input_bytes {
    raise invalid(
      "input_limit",
      path,
      "input exceeds \{limits.max_input_bytes} bytes",
    )
  }
  match format {
    Protobuf => {
      let normalized = normalize_wire(
        bytes[:],
        ExportProfilesServiceRequest,
        path,
        0,
      )
      parse_request(normalized.unwrap_or(bytes), path)
    }
    ProtoJson => {
      let json = @json.parse(
        @utf8.decode(bytes[:], ignore_bom=true),
        reject_duplicate_keys=true,
        preserve_number_repr=true,
      ) catch {
        error => raise incompatible("invalid_json", path, "\{error}")
      }
      let binary = json_wire(json, ExportProfilesServiceRequest, path, 0) catch {
        Structural(d) => raise Structural(d)
        FormatError(d) => raise FormatError(d)
        error => raise incompatible("invalid_json", path, "\{error}")
      }
      parse_request(binary, path)
    }
  }
}

///|
/// Encode an export using the pinned protobuf codec or canonical ProtoJSON.
pub fn encode(request : Export, format : Format) -> Bytes raise ProfileError {
  let json = Json::object(request.root)
  match format {
    ProtoJson => @utf8.encode(json.stringify() + "\n")
    Protobuf =>
      try {
        let binary = json_wire(json, ExportProfilesServiceRequest, "output", 0)
        let request = @otlp.ExportProfilesServiceRequest::read(
          @pb.BytesReader::from_bytes(binary),
        )
        let writer = @buffer.Buffer()
        request.write(writer)
        writer.to_bytes()
      } catch {
        Structural(d) => raise Structural(d)
        FormatError(d) => raise FormatError(d)
        error => raise incompatible("codec_conversion", "output", "\{error}")
      }
  }
}
