# Evaluation results

- [R script to collect feedback results](collect_feedback.R)
- [The collected feedback (as a .csv table)](feedback.csv)
- [The collected feedback (as a Markdown table)](feedback.md)

## Summary

I asked Google Gemini to go through all the evaluation results then summarize.

???- question "What was the data?"

    This is the raw data I uploaded:

    [`evaluation_comments_per_person.csv`](evaluation_comments_per_person.csv)

???- question "What was the prompt?"

    Prompt 1:
     
    ```text
    Summarize what was said about Richel.
    Summarize these results in Markdown file that has two bulleted lists:
    one for praise and one criticism.
    ```

    Prompt 2:

    ```text
    Limit the Markdown file to 80 characters per line.
    Add a summary section about what people think about Richel
    Add a section about what to expect when you are in Richel's classroom.
    ```

Here is the summary about me:

## Evaluation Summary: Richel

This document provides a comprehensive synthesis of participant feedback
and evaluations recorded for Richel (Richèl Bilderbeek) across various
computational training courses and workshops, including sessions organized by
NAISS, UPPMAX, NBIS, and Uppsala Makerspace. The evaluations span technical
domains such as Linux command-line tools, High-Performance Computing (HPC),
Python, R, and software development practices.

## 1. Summary of What People Think About Richel

Overall, participants and colleagues regard Richel as an exceptionally
dedicated, knowledgeable, and enthusiastic educator who invests substantial
energy into creating engaging technical courses.

* **Broad Admiration**: Learners frequently describe him as welcoming,
  approachable, patient, and possessing a vibrant sense of humour that brings
  otherwise dry or intimidating technical topics to life.
* **Instructional Dedication**: He is widely recognized for putting immense
  effort into preparing comprehensive course repositories, practical exercises,
  and self-study materials.
* **Polarizing High Energy**: His trademark enthusiasm is appreciated by many
  as motivating and dynamic, but several learners perceive it as intense,
  exhausting, or occasionally overwhelming.
* **Disciplined Structure**: People view him as very organized and punctual,
  particularly in his enforcement of regular breaks, though a minority of
  participants perceive his adherence to schedules as overly rigid.
* **Linguistic Perception**: In Swedish-language courses, learners find him kind
  and supportive, though his direct phrasing and archaic word choices can
  inadvertently sound demanding to some native speakers.

## 2. What to Expect in Richel's Classroom

Attending a workshop or training course taught by Richel involves a distinct
instructional format characterized by active engagement, rapid pace, and
structured collaboration.

* **High Interactivity Over Lectures**: Expect minimal passive listening.
  Classes heavily emphasize practical type-alongs, terminal demonstrations, and
  frequent hands-on exercises.
* **Collaborative Breakout Rooms**: Students are regularly placed in small
  breakout groups to solve technical problems, compare approaches, and assist
  peers, while Richel cycles through rooms to troubleshoot.
* **Active Inquiries and Direct Questions**: Expect frequent check-in
  questions, including "cold calls" to test conceptual understanding; while he
  addresses incorrect answers gently and constructively, participants may feel
  put on the spot.
* **Brisk Instructional Pacing**: Sessions move quickly through substantial
  technical ground; absolute beginners should anticipate having to work briskly
  to keep up with file operations and exercises.
* **Strictly Timed Breaks with Software Alerts**: Expect breaks to be
  strictly enforced via automated timer software that signals the exact start
  and end of rest periods.
* **Extensive Supplementary Materials**: Students receive access to detailed
  GitHub materials, recommended textbooks, short video demos, and shared Q&A
  documents for interactive note-taking and troubleshooting.

## 3. Commendations and Strengths (Praise)

Participant reviews across multiple institutions consistently highlight
valuable instructional qualities and interpersonal strengths.

* **Engaging and Interactive Teaching Style**:
    * Creates lively, interactive learning environments that sustain focus during
    long technical sessions.
    * Facilitates effective peer collaboration and joint problem-solving using
    small breakout rooms.
    * Breaks down complex computing abstractions (such as HPC cluster pipelines
    and Linux syntax) into manageable, stepwise instructions.
    * Conducts live terminal demonstrations, Test-Driven Development (TDD), and
    pair programming that show real workflows in real time.
    * Formulates thought-provoking questions at the beginning of modules to
    stimulate discussion and critical thinking.

* **Supportive and Encouraging Demeanour**:
    * Brings contagious enthusiasm, warmth, and humor to the classroom, helping
    demystify complex technical tools.
    * Demonstrates patience, humility, and dedication when assisting learners who
    encounter technical roadblocks.
    * Handles mistaken answers gently, fostering psychological safety and
    easing learner anxiety about participating.
    * Regularly visits breakout rooms to offer active troubleshooting and
    supportive feedback on individual cluster or login errors.

* **Curriculum Design and Preparation**:
    * Develops thorough, high-quality documentation and GitHub repositories that
    remain valuable as long-term references.
    * Supplies practical learning aids, including curated Q&A documents,
    recommended textbooks, and recorded demo videos.
    * Thoughtfully structures materials by labeling advanced exercises as
    optional, allowing students to progress at varying speeds.
    * Diligently manages cognitive fatigue by enforcing regular, predictable
    breaks using visual timer software.

## 4. Constructive Feedback and Areas for Improvement (Criticism)

Alongside positive feedback, participants noted recurring friction points
related to pacing, questioning dynamics, and classroom management.

* **Pacing, Practice Time, and Schedule Rigidity**:
    * Fast tempo in introductory Python, R, and BASH courses left some absolute
    beginners struggling to open files and complete exercises on time.
    * Several learners felt constrained by limited exercise time and suggested
    spreading content over additional days or reducing exercise volume.
    * Punctuality and schedule adherence were occasionally perceived as overly
    rigid, with some participants noting strict time limits felt intrusive.
    * Brief five-minute introductory segments prior to hands-on projects were
    viewed as insufficient to establish clear context.

* **Instructional Intensity and Perceived Stress**:
    * High instructional energy was described by some participants as intense,
    tiring, or difficult to keep up with over full-day courses.
    * In hands-on maker workshops (such as Arduino and Blender sessions),
    attendees observed moments where he appeared stressed or hurried.

* **Questioning Dynamics and Attunement**:
    * Direct questioning and "cold calls" caused discomfort for students who did
    not yet know the concepts and felt forced to speak up unprepared.
    * Occasional comments noted instances where he did not fully listen to
    participant queries or seemed to misunderstand the student's question.
    * Some attendees requested that designated breaks remain free of technical
    discussions to permit genuine mental rest.

* **Linguistic Delivery in Swedish**:
    * In Swedish-medium courses, rapid speech made comprehension difficult for
    certain participants.
    * Occasional non-native word choices and archaic expressions inadvertently
    sounded overly demanding or harsh (e.g., using "ni måste ha rast").
    * Feedback requested clearer, more deliberate Swedish articulation in youth
    maker sessions.

* **Instructional Framing and Exercise Clarity**:
    * Some exercise prompts in advanced programming modules were considered
    ambiguous or difficult to interpret without guidance.
    * More experienced students in introductory courses wished for deeper
    discussions in breakout rooms on tool trade-offs.
    * A few learners expressed a preference for more foundational theory and
    structured reading before diving straight into exercises.
