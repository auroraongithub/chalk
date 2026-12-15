Normalization reduces redundancy (repeated data) in the database. 1NF requires atomic values, with one value per cell and no repeating groups. 2NF requires 1NF plus no partial dependency on a composite key.

<callout icon="⚠️" color="yellow_bg">
	**Exam focus**
	- [00:36] MARK: student flagged this moment as important (1NF example: phone column with three numbers)
	- [00:40] "Tandaan niyo to ha, lalabas to sa prelim": 1NF is atomic values
	- [01:10] Quiz next Friday, covering ER diagrams up to 2NF
</callout>

## Normalization {toggle="true"}
	- **Normalization** reduces redundancy in the database.
	<details>
	<summary>Professor's words</summary>
		- Purpose: "para ma-reduce yung redundancy sa database natin" (to reduce redundancy).
		- "Yung paulit-ulit na data, yun yung gusto nating tanggalin" (repeated data is what we want to remove).
		- Context: last meeting was ER diagrams; today is normalization.
	</details>

## First Normal Form (1NF) {toggle="true"}
	- Every cell holds only one value: **atomic values**.
	- No repeating groups.
	- Exam: "lalabas to sa prelim."
	<details>
	<summary>Professor's words</summary>
		- "Bawat cell dapat isa lang yung value." (each cell should have only one value)
		- "Walang repeating groups." (no repeating groups)
		- "Tandaan niyo to ha, lalabas to sa prelim: 1NF is atomic values."
	</details>
	<details>
	<summary>Example: Student table with several phone numbers</summary>
		- A student table has a phone column holding three numbers in one cell.
		- This is not 1NF.
	</details>

## Second Normal Form (2NF) {toggle="true"}
	- Must already be in 1NF.
	- No **partial dependency**: with a composite key, every non-key column must depend on the whole key.
	<details>
	<summary>Professor's words</summary>
		- "Dapat 1NF na siya, tapos walang partial dependency."
		- "Kung composite key, lahat ng non-key columns dapat naka-depend sa buong key." (all non-key columns must depend on the entire key)
	</details>
	<details>
	<summary>Example: Enrollment table</summary>
		- The key is student ID + course code (composite).
		- If student name depends only on student ID, that is a partial dependency: "partial dependency yan."
	</details>
	<details>
	<summary>Note: only one 2NF example in the lecture</summary>
		- The professor gave only the Enrollment table example for 2NF [01:00-01:05]. No second example was said, so none is added here.
	</details>

## Announcements {toggle="true"}
	- Quiz next Friday. Coverage: ER diagrams up to 2NF.

## Flashcards {toggle="true"}
	What is the purpose of normalization? :: To reduce redundancy (repeated data) in the database.
	What does 1NF require? :: Atomic values: each cell holds only one value, with no repeating groups.
	Is a phone column with three numbers in one cell 1NF? :: No, it violates 1NF.
	What does 2NF require? :: The table is already in 1NF and has no partial dependency.
	What is a partial dependency? :: A non-key column that depends on only part of a composite key.
	In an enrollment table keyed by student ID + course code, what is an example of partial dependency? :: Student name depending only on student ID.
	In 2NF, what must non-key columns depend on in a composite key? :: The whole key.
	What does the quiz next Friday cover? :: ER diagrams up to 2NF.

- my own line
