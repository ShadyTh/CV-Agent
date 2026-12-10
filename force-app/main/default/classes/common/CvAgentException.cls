/**
 * Base exception of the CV Agent.
 *
 * The message of a CvAgentException is always safe to show to a recruiter: it never contains stack traces,
 * record data or CV content. Entry points (controllers, agent actions, jobs) turn these into friendly messages
 * and log the exception type; any other exception type is reported as a generic failure.
 */
public virtual class CvAgentException extends Exception {
}
