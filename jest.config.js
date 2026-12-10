const { jestConfig } = require("@salesforce/sfdx-lwc-jest/config");

module.exports = {
  ...jestConfig,
  moduleNameMapper: {
    // Records navigation requests so tests can assert them (the default stub ignores them).
    "^lightning/navigation$": "<rootDir>/jest-mocks/lightning/navigation"
  },
  modulePathIgnorePatterns: ["<rootDir>/.localdevserver"]
};
