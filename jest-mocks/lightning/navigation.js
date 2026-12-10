/**
 * Jest mock for lightning/navigation. The stub in sfdx-lwc-jest ignores Navigate calls; this one records the
 * last page reference so tests can check where a component sends the user.
 */
import { createTestWireAdapter } from "@salesforce/wire-service-jest-util";

export const CurrentPageReference = createTestWireAdapter(jest.fn());

const Navigate = Symbol("Navigate");
const GenerateUrl = Symbol("GenerateUrl");

let lastNavigation;

export const NavigationMixin = (Base) =>
  class extends Base {
    [Navigate](pageReference, replace) {
      lastNavigation = { pageReference, replace };
    }

    [GenerateUrl](pageReference) {
      lastNavigation = { pageReference };
      return Promise.resolve("https://www.example.com");
    }
  };
NavigationMixin.Navigate = Navigate;
NavigationMixin.GenerateUrl = GenerateUrl;

/** @returns {{pageReference: object, replace: boolean}|undefined} the last navigation request */
export const getNavigateCalledWith = () => lastNavigation;

export const resetNavigation = () => {
  lastNavigation = undefined;
};
