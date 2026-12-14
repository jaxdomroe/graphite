# Warning set applied to first-party targets only.
function(graphite_warnings target)
    target_compile_options(${target} PRIVATE
        -Wall -Wextra -Wpedantic
        -Wno-unused-parameter
        -Wno-missing-field-initializers
        -Wno-gnu-anonymous-struct
        -Wno-nested-anon-types -Wno-gnu-conditional-omitted-operand)
endfunction()
