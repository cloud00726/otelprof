///|
#derive(ToJson)
pub(all) struct Statistics {
  resources : Int32
  scopes : Int32
  profiles : Int32
  samples : Int32
  dictionary : Map[String, Int32]
}

///|
/// Count transport records and dictionary entries without modifying the request.
pub fn statistics(request : Export) -> Statistics {
  let resources = entries(request.root, "resourceProfiles")
  let mut scopes = 0
  let mut profiles = 0
  let mut samples = 0
  for resource in resources {
    let groups = entries(object(resource), "scopeProfiles")
    scopes += groups.length()
    for group in groups {
      let records = entries(object(group), "profiles")
      profiles += records.length()
      for record in records {
        samples += entries(object(record), "samples").length()
      }
    }
  }
  let dict = dictionary(request)
  let counts : Map[String, Int32] = Map([])
  for i, table in tables {
    counts[table.snake] = dict[i].length()
  }
  {
    resources: resources.length(),
    scopes,
    profiles,
    samples,
    dictionary: counts,
  }
}

///|
#derive(ToJson)
pub(all) struct SamplePath {
  resource : Int32
  scope : Int32
  profile : Int32
  sample : Int32
}

///|
#derive(ToJson)
pub(all) struct Inspection {
  statistics : Statistics
  validation : Validation
  sample : Json?
}

///|
fn item_at(
  items : Array[Json],
  n : Int32,
  path : String,
) -> Json raise ProfileError {
  if n < 0 || n >= items.length() {
    raise incompatible(
      "sample_selection",
      path,
      "selection \{n} is outside [0, \{items.length()})",
    )
  }
  items[n]
}

///|
/// Inspect an export, optionally resolving one sample and its full transport context.
pub fn inspect(
  request : Export,
  sample? : SamplePath,
  limits~ : Limits = Limits::default(),
  path~ : String = "input[0]",
) -> Inspection raise ProfileError {
  let validation = validate(request, limits~, path~)
  let expanded = match sample {
    Some(selection) if validation.valid => {
      let rp = "\{path}.resource_profiles[\{selection.resource}]"
      let resource = item_at(
        entries(request.root, "resourceProfiles"),
        selection.resource,
        rp,
      )
      let sp = "\{rp}.scope_profiles[\{selection.scope}]"
      let scope = item_at(
        entries(object(resource), "scopeProfiles"),
        selection.scope,
        sp,
      )
      let pp = "\{sp}.profiles[\{selection.profile}]"
      let profile = item_at(
        entries(object(scope), "profiles"),
        selection.profile,
        pp,
      )
      let location = "\{pp}.samples[\{selection.sample}]"
      let record = item_at(
        entries(object(profile), "samples"),
        selection.sample,
        location,
      )
      let semantic = expand_dictionary(dictionary(request))
      Some(
        Json::object({
          "path": Json::string(location),
          "resource": expand_message(
            resource,
            ResourceProfiles,
            semantic,
            exclude="scope_profiles",
          ),
          "scope": expand_message(
            scope,
            ScopeProfiles,
            semantic,
            exclude="profiles",
          ),
          "profile": expand_message(
            profile,
            Profile,
            semantic,
            exclude="samples",
          ),
          "sample": expand_message(record, Sample, semantic),
        }),
      )
    }
    _ => None
  }
  { statistics: statistics(request), validation, sample: expanded, }
}
