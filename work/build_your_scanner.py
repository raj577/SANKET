"""A beginner exercise. Edit the three marked rules and run this file again."""


def valid_symbol_count(count):
    # Rule 1. A scan can start with zero symbols. A negative count is invalid.
    return count > 0


def grade_for(score):
    # Rule 2. A score exactly on a cutoff earns that grade.
    grades = [("A+", 2000), ("A", 1500), ("B+", 1000), ("B", 700), ("C", 400)]
    for grade, cutoff in grades:
        if score > cutoff:
            return grade
    return "Ignore"


def can_publish(candidate_status):
    # Rule 3. A candidate is eligible for publication only after approval.
    return candidate_status == "PENDING"


def check_rule(function, examples):
    for value, expected in examples:
        actual = function(value)
        if actual != expected:
            print(f"  Try again: {function.__name__}({value!r})")
            print(f"  Your code returned {actual!r}. Expected {expected!r}.")
            return False
    print(f"  Passed all {len(examples)} examples.")
    return True


if __name__ == "__main__":
    lessons = [
        ("1. Validate a scan", valid_symbol_count,
         [(-1, False), (0, True), (3, True)]),
        ("2. Award a grade", grade_for,
         [(399, "Ignore"), (400, "C"), (401, "C"), (700, "B"),
          (1000, "B+"), (1500, "A"), (2000, "A+")]),
        ("3. Publish after review", can_publish,
         [("PENDING", False), ("APPROVED", True), ("PUBLISHED", False)]),
    ]
    for title, rule, examples in lessons:
        print(title)
        if not check_rule(rule, examples):
            print("Edit the rule near the top of this file, save it, and run again.")
            break
    else:
        print("All three rules passed. Your scanner accepts, grades, and checks approval.")
