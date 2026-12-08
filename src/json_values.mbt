///|
fn digit(byte : Byte) -> Bool {
  byte >= 48 && byte <= 57
}

///|
// Convert ProtoJSON decimal/exponent notation to an exact integer string.
// Reject fractional digits rather than rounding through a Double.
fn decimal_integer(value : Json, path : String) -> String raise ProfileError {
  let text = match value {
    Number(_, repr~) => repr.unwrap_or(value.stringify())
    String(text) => text
    _ => ""
  }
  let bytes = @utf8.encode(text)
  let fail = () => {
    incompatible(
      "invalid_integer", path, "expected an exact integer in the field's range",
    )
  }
  guard !bytes.is_empty() else { raise fail() }
  let negative = bytes[0] == 45
  let mut pos = if negative { 1 } else { 0 }
  let first = pos
  while pos < bytes.length() && digit(bytes[pos]) {
    pos += 1
  }
  guard pos > first else { raise fail() }
  let digits = @buffer.Buffer()
  digits.write_bytesview(bytes[first:pos])
  let mut fraction = 0
  if pos < bytes.length() && bytes[pos] == 46 {
    pos += 1
    let start = pos
    while pos < bytes.length() && digit(bytes[pos]) {
      pos += 1
    }
    guard pos > start else { raise fail() }
    fraction = pos - start
    digits.write_bytesview(bytes[start:pos])
  }
  let mut exponent = 0
  if pos < bytes.length() && (bytes[pos] == 101 || bytes[pos] == 69) {
    pos += 1
    let neg = pos < bytes.length() && bytes[pos] == 45
    if pos < bytes.length() && (bytes[pos] == 43 || bytes[pos] == 45) {
      pos += 1
    }
    let start = pos
    while pos < bytes.length() && digit(bytes[pos]) {
      // An exponent beyond the entire input has no useful nonzero result.
      if exponent.to_int64() <= bytes.length().to_int64() + 20L {
        let next = exponent.to_int64() * 10L +
          (bytes[pos].to_int() - 48).to_int64()
        exponent = next.min(2147483647L).to_int()
      }
      pos += 1
    }
    guard pos > start else { raise fail() }
    if neg {
      exponent = -exponent
    }
  }
  guard pos == bytes.length() else { raise fail() }
  let encoded = digits.to_bytes()
  let mut start = 0
  while start < encoded.length() && encoded[start] == 48 {
    start += 1
  }
  if start == encoded.length() {
    return "0"
  }
  let scale = exponent.to_int64() - fraction.to_int64()
  let result_length = (encoded.length() - start).to_int64() + scale
  guard result_length > 0L && result_length <= 20L else { raise fail() }
  let end = (encoded.length().to_int64() + scale.min(0L)).to_int()
  for i in end..<encoded.length() {
    if encoded[i] != 48 {
      raise fail()
    }
  }
  let result = @buffer.Buffer()
  if negative {
    result.write_byte(45)
  }
  result.write_bytesview(encoded[start:end])
  for _ in 0..<scale.max(0L).to_int() {
    result.write_byte(48)
  }
  @utf8.decode_lossy(result.to_bytes()[:])
}

///|
fn hex_digit(n : Byte) -> Int32 {
  if n >= 48 && n <= 57 {
    return n.to_int() - 48
  }
  if n >= 65 && n <= 70 {
    return n.to_int() - 55
  }
  if n >= 97 && n <= 102 {
    return n.to_int() - 87
  }
  -1
}

///|
// Collector OTLP/JSON IDs use hex. Canonical ProtoJSON output uses base64.
fn json_blob(text : String, path : String) -> Bytes raise {
  let n = if path.has_suffix(".span_id") {
    8
  } else if path.has_suffix(".trace_id") || path.has_suffix(".profile_id") {
    16
  } else {
    0
  }
  if n > 0 && text.length() == n * 2 {
    let ascii = @utf8.encode(text)
    if ascii.length() == n * 2 && ascii.iter().all(byte => hex_digit(byte) >= 0) {
      let output = @buffer.Buffer()
      for i in 0..<n {
        output.write_byte(
          (hex_digit(ascii[i * 2]) * 16 + hex_digit(ascii[i * 2 + 1])).to_byte(),
        )
      }
      return output.to_bytes()
    }
  }
  @base64.decode(text) catch {
    _ => @base64.decode(text, url_safe=true)
  }
}
