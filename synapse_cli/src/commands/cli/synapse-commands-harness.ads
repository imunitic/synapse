--  `synapse harness list`: each harness and what of Synapse it has.
--  `synapse harness session`: what starting a harness with Synapse takes when
--  it is not installed in it, made in a folder of the caller's.

package Synapse.Commands.Harness is

   function Run (Env : Environment; Args : Lists.Vector) return Exit_Code;

end Synapse.Commands.Harness;
