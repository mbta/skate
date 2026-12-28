module.exports = {
  loader: "sass-loader",
  options: {
    sassOptions: {
      quietDeps: true,
      silenceDeprecations: [
        "import",
        "global-builtin",
        "if-function",
        "color-functions",
      ],
    },
  },
}
