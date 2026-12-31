import Foundation
@testable import NoticeCore

let seoul = KoreanFormat.gregorian(timeZone: TimeZone(identifier: "Asia/Seoul")!)

func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
    seoul.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
}

/// 2027년 3월 2일 화요일 오전 9시
let now = date(2027, 3, 2, 9)

enum Sample {
    static let school = """
    2027학년도 가정통신문
    3학년 현장체험학습 안내
    학부모님 안녕하십니까? 3학년 현장체험학습을 아래와 같이 실시하오니 협조 부탁드립니다.
    1. 일시: 2027. 3. 12.(금) 09:00 ~ 15:30
    2. 장소: 국립과천과학관
    3. 준비물: 도시락, 물통, 돗자리, 필기도구(연필, 지우개)
    4. 참가 신청서를 3월 5일(금)까지 담임선생님께 제출해 주시기 바랍니다.
    5. 참가비 납부 기간: 3. 3.(수) ~ 3. 8.(월) 17:00
    2027. 3. 2.
    한빛초등학교장
    """

    static let apartment = """
    승강기 정기점검 안내
    입주민 여러분께 알려드립니다.
    ■ 일시 : 3월 9일(화) 오전 10시 ~ 12시
    ■ 대상 : 101동 ~ 105동
    ■ 음식물 쓰레기 카드 신청은 3/15까지 관리사무소로 접수해 주세요.
    햇살아파트 관리사무소장
    """

    static let hospital = """
    건강검진 예약 안내
    예약일시: 2027년 3월 18일 목요일 오후 2시 30분
    검사 전날 밤 9시 이후에는 금식하셔야 합니다.
    내원 시 신분증과 진료의뢰서를 지참해 주세요.
    문의: 02-1234-5678
    튼튼내과의원
    """
}
