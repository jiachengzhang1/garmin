import Toybox.Lang;
import Toybox.Test;

// Same vector as server/internal/auth/vector_test.go. If either side changes
// the signing format, both tests fail.
(:test)
function signerMatchesServer(logger as Logger) as Boolean {
    var canon = Signer.canonical("POST", "/v1/commands", 1800000000,
        "00112233445566778899aabbccddeeff", "d_0123456789abcdef", "cmd=lock");
    Test.assertEqual(canon,
        "TR1\nPOST\n/v1/commands\n1800000000\n00112233445566778899aabbccddeeff\nd_0123456789abcdef\n" +
        "13814019e3e9a435a6468c847925b744918d21ec454188d7c53bff733667c15e");
    var sig = Signer.signWith(Signer.utf8("0123456789abcdef0123456789abcdef"), canon);
    Test.assertEqual(sig, "JnJA6sjjYEFGOpqfP6SdQFMXDsaX0g8mvQ4m8HLiGBY=");
    return true;
}

(:test)
function emptyPayloadHash(logger as Logger) as Boolean {
    Test.assertEqual(Signer.sha256Hex(""), "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855");
    return true;
}

(:test)
function hexIsLowercase(logger as Logger) as Boolean {
    Test.assertEqual(Signer.toHex([0, 15, 171, 255]b), "000fabff");
    return true;
}

(:test)
function jobErrorsAreFriendly(logger as Logger) as Boolean {
    Test.assert(Errors.job("asleep").length() > 0);
    Test.assert(Errors.job("unknown_thing").length() > 0);
    return true;
}
