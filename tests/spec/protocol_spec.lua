local assert = require("tests.assert")
local protocol = require("polkit.protocol")

describe("protocol", function()
  it("round-trips a hello message", function()
    local message = { type = "hello", version = 1, pid = 42, mode = "per_request" }
    local decoded = protocol.decode(protocol.encode(message))

    assert.are.equal("hello", decoded.type)
    assert.are.equal(1, decoded.version)
    assert.are.equal(42, decoded.pid)
    assert.are.equal("per_request", decoded.mode)
  end)

  it("round-trips arbitrary secret bytes", function()
    local secret = "\0\1\255hunter2\n"
    assert.are.equal(secret, protocol.decode_secret(protocol.encode_secret(secret)))
  end)

  it("keeps an empty secret distinct from a missing one", function()
    assert.are.equal("", protocol.encode_secret(""))
    assert.are.equal("", protocol.decode_secret(""))
  end)

  it("uses standard base64", function()
    assert.are.equal("aHVudGVyMg==", protocol.encode_secret("hunter2"))
  end)

  it("decodes null fields as nil", function()
    local decoded = protocol.decode('{"type":"auth_request","subject":null,"details":null}')

    assert.are.equal("auth_request", decoded.type)
    assert.is_nil(decoded.subject)
    assert.is_nil(decoded.details)
  end)

  it("exposes protocol version 1", function()
    assert.are.equal(1, protocol.VERSION)
  end)
end)
