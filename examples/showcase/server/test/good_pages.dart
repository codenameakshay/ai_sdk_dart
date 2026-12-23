/// A cost page without mistakes.
const costPage = r'''root = Col([title, people, nights, table, total])
$people = 2
$nights = 2
title = Title("My estimate", "xl")
people = Slider($people, 1, 6, 1, "People")
nights = Slider($nights, 1, 5, 1, "Nights")
room = 70 * $nights * $people
food = 70 * $nights * $people
bus = 9 * $people
table = Table(["Part", "Euros"], [["Room", @Format(room, "currency", 0, "EUR")], ["Food", @Format(food, "currency", 0, "EUR")], ["Bus", @Format(bus, "currency", 0, "EUR")]])
total = Text("Total " + @Format(room + food + bus, "currency", 0, "EUR"))''';

/// The first plan, without mistakes.
const planPage = r'''root = Col([title, day, map, list, form])
$day = "Saturday"
$pace = "Relaxed"
$focus = "Views"
title = Title("Porto", "xl")
day = SegmentedControl($day, ["Saturday", "Sunday"])
shown = @Filter(stops, "day", "==", $day)
map = Map(@Each(shown, "s", MapMarker(s.name, s.lat, s.lng)))
list = List(@Each(shown, "s", ListItem(s.name)))
form = Form([RadioGroup($pace, ["Relaxed", "Full"]), RadioGroup($focus, ["Food", "Views"]), Button("Update my plan", @ToAssistant("Update my plan"))])
stops = [{day: "Saturday", name: "Bridge", lat: 41.1398, lng: -8.6094}, {day: "Saturday", name: "Tower", lat: 41.1457, lng: -8.6146}, {day: "Sunday", name: "Lawn", lat: 41.1376, lng: -8.6087}, {day: "Sunday", name: "Wall", lat: 41.1421, lng: -8.6090}]''';
