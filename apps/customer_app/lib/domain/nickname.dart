// Độ dài đếm theo code point (`runes`) như zod ở backend: emoji "😀" là 1,
// emoji ghép gồm nhiều code point tính nhiều hơn 1.
const int nicknameMinLength = 2;
const int nicknameMaxLength = 20;

/// Từ bao nhiêu chữ số trở lên thì coi là giống số điện thoại.
const int phoneLikeDigitCount = 9;

final RegExp _digit = RegExp(r'\p{Nd}', unicode: true);

/// Ký tự điều khiển (xuống dòng, tab, NUL...): backend cũng từ chối.
final RegExp _control = RegExp(r'\p{Cc}', unicode: true);

/// Trả về thông báo lỗi, hoặc null nếu biệt danh hợp lệ.
///
/// Đếm mọi chữ số trong chuỗi, nên "090 123 4567", "090.123.4567",
/// "090-123-4567" hay số chen chữ đều bị từ chối.
String? validateNickname(String? input) {
  final value = (input ?? '').trim();
  if (value.isEmpty) return 'Nhập biệt danh để lễ tân gọi bạn';
  if (_control.hasMatch(value)) return 'Biệt danh chứa ký tự không hợp lệ';
  if (value.runes.length < nicknameMinLength) {
    return 'Biệt danh cần ít nhất $nicknameMinLength ký tự';
  }
  if (value.runes.length > nicknameMaxLength) {
    return 'Biệt danh tối đa $nicknameMaxLength ký tự';
  }
  if (_digit.allMatches(value).length >= phoneLikeDigitCount) {
    return 'Biệt danh không được giống số điện thoại';
  }
  return null;
}
