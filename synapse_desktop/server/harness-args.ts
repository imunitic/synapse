// The variable that keeps the Synapse brain out of a harness that is only asked about itself,
// such as for its usage: to the brain it would be one more session, and the usage is read every
// few minutes.
export const NO_BRAIN = { SYNAPSE_BRAIN: 'off' }
