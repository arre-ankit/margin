// Made from packages/words/words.json by `npm run words`. Change the words there, not here.
enum Words {
	static let kinds: [String: (one: String, many: String, empty: String)] = [
		"note": ("Page", "Pages", "A page can be about anything: an idea, a course, an article, a company."),
		"book": ("Book", "Books", "Search for a book to fill in its author and chapters."),
		"video": ("Video", "Videos", "Share or paste a YouTube link. Its chapters fill in by themselves."),
		"problem": ("Problem", "Problems", "Share or paste a LeetCode link. Margin tells you when to solve it again."),
		"find": ("Find", "Finds", "Keep things you love here: a screenshot, an animation, a link, a video, a skill."),
		"chapter": ("Chapter", "Chapters", ""),
		"snippet": ("Note", "Notes", ""),
	]
	static let stages: [(id: String, label: String, hint: String, code: Bool)] = [
		("first", "Tries", "Your code, or a few words. You can leave this empty.", true),
		("thinking", "How I thought", "Where did you start, what did you rule out, and why?", false),
		("solution", "Solution", "The version you'd want to remember", true),
		("notes", "Notes", "The pattern, the complexity, what to remember", false),
	]
	static let watch: [(id: String, label: String)] = [
		("to", "To watch"),
		("watching", "Watching"),
		("done", "Done"),
	]
	static let results: [(id: String, label: String, days: [Int])] = [
		("alone", "Solved alone", [3, 7, 30]),
		("hint", "Needed a hint", [2]),
		("saw", "Saw the answer", [1]),
	]
	/// Why you kept a find, each with the color of its ribbon.
	static let finds: [(id: String, one: String, many: String, color: UInt32)] = [
		("inspiration", "Inspiration", "Inspiration", 0xFF7A5C),
		("component", "Component", "Components", 0x6EA8FF),
		("skill", "Skill", "Skills", 0x4CC38A),
		("tool", "Tool", "Tools", 0xFFC53D),
		("watch", "Watch & read", "Watch & read", 0xF29AD4),
		("random", "Random", "Random", 0xB7A6F6),
	]
	static let `everything` = "Everything"
	static let `notes` = "Notes"
	static let `history` = "History"
	static let `knewOn` = "What you knew on"
	static let `quietDay` = "Nothing written that day."
	static let `noHistory` = "Write your first note, and your history starts here."
	static let `changeTopics` = "Change topics"
	static let `addTopic` = "Add a topic"
	static let `findTopic` = "Find or make a topic"
	static let `done` = "Done"
	static let `saveFind` = "Save a find"
	static let `findField` = "Paste a link, or write anything"
	static let `sorts` = "Margin will pick a tab"
	static let `copyInstall` = "Copy install command"
	static let `whyLike` = "What do you like about it?"
	static let `whatILike` = "What I like"
	static let `sameFeeling` = "Same feeling"
	static let `searchFinds` = "Search your finds"
	static let `noFinds` = "Nothing here yet"
	static let `shuffle` = "Shuffle"
	static let `newest` = "Newest first"
	static let `dropFind` = "Drop it to save it"
	static let `chooseFile` = "Choose a file"
	static let `changePicture` = "Change picture"
	static let `notAFind` = "Choose a picture or a video."
	static let `next` = "Next"
	static let `previous` = "Previous"
	static let `close` = "Close"
	static let `trash` = "Trash"
	static let `security` = "Security"
	static let `nothingAbout` = "Nothing saved about this yet."
	static let `appearance` = "Appearance"
	static let `automatic` = "Automatic"
	static let `light` = "Light"
	static let `dark` = "Dark"
	static let `lightMode` = "Light mode"
	static let `darkMode` = "Dark mode"
	static let `signOut` = "Sign out"
	static let `signOutEverywhere` = "Sign out everywhere"
	static let `signOutEverywhereSure` = "Sign out every device"
	static let `new` = "New"
	static let `create` = "Create"
	static let `creating` = "Creating…"
	static let `save` = "Save"
	static let `cancel` = "Cancel"
	static let `edit` = "Edit"
	static let `name` = "Name"
	static let `author` = "Author"
	static let `topic` = "Topic"
	static let `noTopic` = "No topic"
	static let `videoField` = "YouTube link"
	static let `all` = "All"
	static let `whySave` = "Why save this?"
	static let `alreadySaved` = "Already in Margin"
	static let `problemField` = "LeetCode link or name"
	static let `example` = "Example"
	static let `trick` = "The trick"
	static let `trickHint` = "The one idea that cracks it"
	static let `showTrick` = "Show the trick"
	static let `hideTrick` = "Hide it"
	static let `howDidItGo` = "How did it go?"
	static let `addTry` = "Add a try"
	static let `notTried` = "Not tried yet"
	static let `solveAgain` = "Solve again"
	static let `timeAgain` = "Time to solve this again"
	static let `hiddenNotes` = "Your notes are hidden, so you can test yourself."
	static let `showNotes` = "Show my notes"
	static let `notYouTube` = "Paste the video's YouTube link."
	static let `notLeetCode` = "That isn't a LeetCode link. Type the problem's name instead."
	static let `chaptersField` = "Chapters, one per line"
	static let `addChapter` = "Add a chapter"
	static let `searching` = "Searching…"
	static let `noBook` = "No match. You can still type the details yourself."
	static let `findingChapters` = "Looking for the chapters…"
	static let `noChapters` = "No free chapter list for this one. Paste the contents page here, one chapter per line."
	static let `searchEverything` = "Search everything"
	static let `searchLibrary` = "Search your library"
	static let `showMore` = "Show more"
	static let `writeNote` = "Write a note, or paste a link"
	static let `addNote` = "Add a note"
	static let `ownWords` = "Add your own words"
	static let `keptText` = "What you kept"
	static let `keyIdea` = "Key idea"
	static let `cameFrom` = "Where this came from"
	static let `merge` = "Merge"
	static let `mergeWith` = "Merge with…"
	static let `mergePick` = "Pick the note to merge it with"
	static let `mergeThis` = "Merge with this note"
	static let `merged` = "Merged into one note"
	static let `openPdf` = "Open PDF"
	static let `closePdf` = "Close PDF"
	static let `code` = "Code"
	static let `picture` = "Picture"
	static let `screenshot` = "Screenshot"
	static let `drawing` = "Drawing"
	static let `highlight` = "Highlight"
	static let `pen` = "Pen"
	static let `undo` = "Undo"
	static let `openOriginal` = "Open original"
	static let `linked` = "Linked"
	static let `linkSomething` = "Link something"
	static let `linkTo` = "Link to…"
	static let `link` = "Link"
	static let `unlink` = "Unlink"
	static let `nothingLinked` = "Nothing linked yet."
	static let `related` = "Already in your library"
	static let `delete` = "Delete"
	static let `moveToTrash` = "Move to trash"
	static let `restore` = "Restore"
	static let `deleteNow` = "Delete now"
	static let `deleteForGood` = "Delete for good"
	static let `trashEmpty` = "Nothing in the trash"
}
